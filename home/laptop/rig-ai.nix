# The laptop's side of the rig's local AI (modules/rig/ml.nix, modules/rig/chat.nix):
#   - `chat` / the "Rig Chat" launcher entry open Open WebUI on the rig.
#   - `opencode` uses the rig's `coder` model, or the laptop's own Ollama when the rig is
#     off (the fallback is picked by the opencode wrapper below).
#   - The rig's copy of the vault, and the `#vault` knowledge base in Open WebUI, follow the
#     vault every 15 minutes (Documents/auto/common/rig.py vault-sync).
#   - vault-mcp: tools that let the chat models search, read and edit the real vault here
#     (vault_mcp.py); Open WebUI on the rig connects to it over Tailscale.
{
    inputs,
    lib,
    pkgs,
    ...
}:
let
    chatUrl = "https://rig.moose-hoki.ts.net";
    autoPython = "/home/ryan/Documents/auto/lecture/.venv/bin/python";
    opencodePkgs = inputs.nixpkgs-opencode.legacyPackages.${pkgs.stdenv.hostPlatform.system};
    vaultMcpPython = pkgs.python3.withPackages (ps: [
        ps.mcp
        ps.uvicorn
    ]);
in
{
    # `opencode` on the rig's `coder` model; when the rig is off or streaming a game, the
    # laptop's own `coder-lite` (modules/laptop/services/ollama.nix). Ahead of the system's
    # plain opencode on PATH.
    home.packages = [
        (pkgs.writeShellScriptBin "opencode" ''
            if ! ${lib.getExe pkgs.curl} -sf -m 2 http://100.101.139.22:11434/api/version >/dev/null; then
                echo "opencode: rig unavailable, using the laptop's coder-lite model" >&2
                export OPENCODE_CONFIG_CONTENT='{"model":"laptop/coder-lite","small_model":"laptop/coder-lite"}'
            fi
            exec ${opencodePkgs.opencode}/bin/opencode "$@"
        '')

        # Open WebUI: the HTTPS name when this machine can resolve it (the /etc/hosts entry in
        # modules/laptop/networking/tailscale.nix), else the local rig-chat-proxy below.
        (pkgs.writeShellScriptBin "chat" ''
            if ${pkgs.glibc.bin}/bin/getent hosts rig.moose-hoki.ts.net >/dev/null; then
                exec ${pkgs.xdg-utils}/bin/xdg-open ${chatUrl}
            fi
            exec ${pkgs.xdg-utils}/bin/xdg-open http://127.0.0.1:8081
        '')
        pkgs.caddy # rig-chat-proxy
    ];

    xdg.desktopEntries.rig-chat = {
        name = "Rig Chat";
        genericName = "Local AI chat";
        comment = "Open WebUI on the rig (Tailscale)";
        exec = "chat";
        icon = "internet-chat";
        categories = [ "Network" ];
    };

    xdg.configFile."opencode/opencode.jsonc".text = builtins.toJSON {
        "$schema" = "https://opencode.ai/config.json";
        model = "rig/coder";
        small_model = "rig/coder";
        # Local models only; nothing leaves the tailnet.
        enabled_providers = [
            "rig"
            "laptop"
        ];
        autoupdate = false;
        share = "disabled";
        # No prompts for edits, reads or ordinary commands, but ask before anything that
        # ships, rewrites history or touches the system. Last matching rule wins, and toJSON
        # sorts keys, so "*" lands first. (In peckhamr.com, "commit" means push + deploy.)
        permission = {
            "*" = "allow";
            bash = {
                "*" = "allow";
                "git push*" = "ask";
                "git reset*" = "ask";
                "git stash*" = "ask";
                "git clean*" = "ask";
                "git rebase*" = "ask";
                "git checkout -- *" = "ask";
                "npm run deploy*" = "ask";
                "*deploy-rig.sh*" = "ask";
                "*rebuild.sh*" = "ask";
                "nixos-rebuild*" = "ask";
                "reb-rig*" = "ask";
                "sudo *" = "ask";
                "rm -rf *" = "ask";
                "wrangler deploy*" = "ask";
                "wrangler secret*" = "ask";
                "sops *" = "ask";
            };
        };
        provider = {
            rig = {
                npm = "@ai-sdk/openai-compatible";
                name = "Rig (RTX 4090)";
                options = {
                    baseURL = "http://100.101.139.22:11434/v1"; # the rig's fixed Tailscale address
                    # big prompts on a cold model take a while to start streaming
                    headerTimeout = 600000;
                    chunkTimeout = 600000;
                };
                models.coder = {
                    name = "Muse Glimmer 1.5 30B (rig)";
                    tool_call = true;
                    reasoning = true;
                    attachment = true;
                    limit = {
                        context = 262144; # modules/rig/ml.nix: the coder alias's num_ctx
                        output = 16384;
                    };
                };
            };
            laptop = {
                npm = "@ai-sdk/openai-compatible";
                name = "Laptop (RTX A2000)";
                options.baseURL = "http://127.0.0.1:11434/v1";
                models.coder-lite = {
                    name = "Qwen3 8B (laptop fallback)";
                    tool_call = true;
                    reasoning = true;
                    limit = {
                        context = 32768;
                        output = 8192;
                    };
                };
            };
        };
    };

    systemd.user = {
        services = {
            # http://127.0.0.1:8081 -> Open WebUI over HTTPS by the rig's IP, checking the certificate
            # against its real name. For when this machine can't resolve rig.moose-hoki.ts.net.
            # Tailscale still sees the laptop as the client, so sign-in works the same.
            rig-chat-proxy = {
                Unit.Description = "Local proxy to Open WebUI on the rig";
                Service = {
                    ExecStart = "${pkgs.caddy}/bin/caddy run --adapter caddyfile --config ${pkgs.writeText "Caddyfile" ''
                        {
                            admin off
                            auto_https off
                        }
                        http://127.0.0.1:8081 {
                            bind 127.0.0.1
                            reverse_proxy https://100.101.139.22 {
                                header_up Host rig.moose-hoki.ts.net
                                transport http {
                                    tls_server_name rig.moose-hoki.ts.net
                                }
                            }
                        }
                    ''}";
                    Restart = "on-failure";
                };
                Install.WantedBy = [ "default.target" ];
            };

            # The chat models' vault tools (port 8765, open on tailscale0 only; the server itself
            # also refuses anyone but the rig). Backups and an edit log: ~/.local/state/vault-mcp.
            vault-mcp = {
                Unit.Description = "Vault tools for the rig's chat models (MCP)";
                Service = {
                    ExecStart = "${vaultMcpPython}/bin/python ${./vault_mcp.py}";
                    Restart = "always";
                    RestartSec = 5;
                };
                Install.WantedBy = [ "default.target" ];
            };

            auto-rig-vault-sync = {
                Unit = {
                    Description = "Sync the vault to the rig and refresh its #vault knowledge base";
                    After = [ "network-online.target" ];
                };
                Service = {
                    Type = "oneshot";
                    WorkingDirectory = "/home/ryan/Documents/auto";
                    ExecStart = "${autoPython} /home/ryan/Documents/auto/common/rig.py vault-sync";
                };
            };
        };
        timers.auto-rig-vault-sync = {
            Unit.Description = "Sync the vault to the rig every 15 minutes";
            Timer = {
                OnBootSec = "5min";
                OnUnitActiveSec = "15min";
                Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
        };
    };
}
