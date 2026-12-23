# The laptop's own Ollama: the opencode fallback when the rig is off (home/laptop/rig-ai.nix).
# The real models live on the rig (modules/rig/ml.nix).
{
    config,
    lib,
    pkgs,
    ...
}:
let
    # qwen3:8b with a context window an agent can work in; 32K with a q8 KV cache still fits
    # the A2000's 8 GB.
    coderLite = pkgs.writeText "Modelfile" ''
        FROM qwen3:8b
        PARAMETER num_ctx 32768
    '';
in
{
    services.ollama = {
        enable = true;
        package = pkgs.ollama-cuda;
        environmentVariables = {
            OLLAMA_FLASH_ATTENTION = "1";
            OLLAMA_KV_CACHE_TYPE = "q8_0";
        };
        loadModels = [ "qwen3:8b" ];
    };

    systemd.services.ollama-aliases = {
        description = "Create the coder-lite Ollama model alias";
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
        script = ''
            until ${lib.getExe config.services.ollama.package} show qwen3:8b >/dev/null 2>&1; do sleep 30; done
            ${lib.getExe config.services.ollama.package} create coder-lite -f ${coderLite}
        '';
    };
}
