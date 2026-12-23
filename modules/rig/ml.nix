# Local AI on the 4090: Ollama for chat (Open WebUI, modules/rig/chat.nix), the coding agent
# (opencode on the laptop) and the laptop's Auto Suite GPU jobs (Documents/auto, which syncs
# code and the vault here over Tailscale SSH and runs the same tools; common/rig.py).
# The jobs need the uv-managed CPython and pip wheels (torch, CUDA, ctranslate2, opencv)
# to run unpatched, so nix-ld is on.
{
    config,
    inputs,
    lib,
    pkgs,
    ...
}:
let
    # Newer Ollama than nixos-26.11 has: Qwen4 needs 0.40.21+ (flake input nixpkgs-ollama).
    ollamaPkgs = import inputs.nixpkgs-ollama {
        inherit (pkgs.stdenv.hostPlatform) system;
        config.allowUnfree = true; # CUDA
    };
    # Short names everything else uses. Each is the model below with a bigger context window
    # (Ollama's default is too small for agents and long notes). Swapping a model is a change
    # here only.
    aliases = {
        # General chat: strongest abliterated model that runs well here. Benchmarked 2026-12-23
        # against huihui_ai/Qwen3.8-abliterated:27b-q5_K: 120-200 tok/s vs 75-125 (MoE, ~12 GB
        # offloaded to RAM) and deeper answers. Needs Ollama 0.40.21+.
        # 256K context costs almost no extra memory on this model: a 242K-token prompt read in
        # at ~1500 tok/s (2.7 min, later turns reuse it) and still generated at 100 tok/s.
        chat = {
            from = "huihui_ai/Qwen4-abliterated:35b-a3b-UD-Q4_K_S";
            ctx = 262144;
        };
        # Coding agent (opencode): Meta Muse Glimmer 1.5, tool calling. 256K costs little here:
        # only 13 of its 52 layers keep the full context (the rest use a 2048-token window),
        # so KV is ~7 KB/token. Measured 2026-12-23: 21.7 GB VRAM with a 212K-token prompt
        # (vs 20.2 GB at 64K), all on the GPU, prefill ~2400 tok/s, and it still recalled
        # facts from the start and middle of that prompt. 512K would leave no headroom.
        coder = {
            from = "muse-glimmer-1.5:30b";
            ctx = 262144;
        };
        # Auto Suite vault tools: vision + tools + thinking in one model.
        vault = {
            from = "qwen3.8:27b";
            ctx = 32768;
        };
    };
    modelfile =
        a:
        pkgs.writeText "Modelfile" ''
            FROM ${a.from}
            PARAMETER num_ctx ${toString a.ctx}
        '';
    nvidia-smi = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi";
in
{
    programs.nix-ld = {
        enable = true;
        # common/env.py also looks for gcc-lib, zlib, libxcb, libglvnd and glib in /nix/store
        # to build LD_LIBRARY_PATH for the wheels; listing them here keeps them on disk.
        libraries = with pkgs; [
            stdenv.cc.cc.lib
            zlib
            glib
            libxcb
            libglvnd
            libGL
            openssl
            curl
        ];
    };

    services.ollama = {
        enable = true;
        package = ollamaPkgs.ollama-cuda;
        # Reachable from the laptop (opencode, Auto Suite) over Tailscale only: the firewall
        # trusts tailscale0 and keeps 11434 closed on the LAN.
        host = "0.0.0.0";
        environmentVariables = {
            OLLAMA_FLASH_ATTENTION = "1";
            OLLAMA_KV_CACHE_TYPE = "q8_0"; # half the KV cache memory, same answers
            OLLAMA_KEEP_ALIVE = "15m";
            # a big model plus the small embedding model (vault search); Ollama still evicts
            # when two big ones would not fit in 24 GB
            OLLAMA_MAX_LOADED_MODELS = "2";
        };
        # Pulled at boot when missing (ollama-model-loader.service).
        loadModels = lib.unique (lib.mapAttrsToList (_: a: a.from) aliases ++ [ "qwen3-embedding:0.6b" ]);
    };

    # (Re)create the aliases once their models are pulled (the first pull is ~80 GB, so this
    # waits for it). `ollama create` only writes a small manifest; the weights are shared.
    systemd.services.ollama-aliases = {
        description = "Create the chat/coder/vault Ollama model aliases";
        wantedBy = [ "multi-user.target" ];
        wants = [ "ollama.service" ];
        after = [ "ollama.service" ];
        environment = config.systemd.services.ollama.environment;
        serviceConfig = {
            # exec, not oneshot: a deploy must not wait for the model downloads
            Type = "exec";
            RemainAfterExit = true;
            DynamicUser = true;
        };
        script = lib.concatStringsSep "\n" (
            lib.mapAttrsToList (
                name: a:
                let
                    ollama = lib.getExe config.services.ollama.package;
                in
                ''
                    until ${ollama} show ${a.from} >/dev/null 2>&1; do sleep 30; done
                    ${ollama} create ${name} -f ${modelfile a}
                ''
            ) aliases
        );
    };

    # Games come first. While Sunshine is streaming (an NVENC session is open), stop Ollama:
    # that frees its VRAM and makes chat requests fail fast instead of stuttering the game.
    # Auto Suite jobs see /run/rig-stream/active and wait for the stream to end.
    systemd.services.rig-stream-guard = {
        description = "Pause local AI while a game stream is running";
        wantedBy = [ "multi-user.target" ];
        after = [ "ollama.service" ];
        path = [ pkgs.systemd ];
        serviceConfig = {
            Restart = "always";
            RestartSec = 5;
            RuntimeDirectory = "rig-stream";
            RuntimeDirectoryMode = "0755";
            RuntimeDirectoryPreserve = true;
        };
        script = ''
            flag=/run/rig-stream/active
            streaming=0
            quiet=0
            [ -e "$flag" ] && streaming=1
            while true; do
                n=$(${nvidia-smi} --query-gpu=encoder.stats.sessionCount --format=csv,noheader,nounits 2>/dev/null | head -n1 | tr -dc 0-9)
                if [ "''${n:-0}" -gt 0 ]; then
                    quiet=0
                    if [ "$streaming" = 0 ]; then
                        streaming=1
                        touch "$flag"
                        echo "stream started: stopping ollama"
                        systemctl stop ollama.service
                    fi
                elif [ "$streaming" = 1 ]; then
                    quiet=$((quiet + 1))
                    # 30 s with no encoder session (a reconnect keeps the pause)
                    if [ "$quiet" -ge 6 ]; then
                        streaming=0
                        rm -f "$flag"
                        echo "stream ended: starting ollama"
                        systemctl start ollama.service
                    fi
                fi
                sleep 5
            done
        '';
    };
}
