# Chat with the rig's models from the laptop or phone: https://rig.moose-hoki.ts.net
#
# Open WebUI listens on localhost only; Tailscale Serve puts it on the tailnet with HTTPS
# and tells it who is asking (Tailscale-User-Login), so there's no separate account or
# password. Web search goes through a private SearXNG on the rig.
#
# What the models can look up, as tools:
#   site    everything for the classes (notes, slides, recordings, homework, exams), through the
#           website's own search, and the course planner (chat_tools.py below)
#   vault   the whole vault: search by words, read, edit (vault/default.nix)
{
    config,
    lib,
    pkgs,
    ...
}:
let
    webuiPort = 8080;
    searxPort = 8888;
    toolsPort = 8766;
in
{
    rig.tailscaleOnly = [
        webuiPort
        443
    ];

    services.open-webui = {
        enable = true;
        host = "127.0.0.1";
        port = webuiPort;
        environment = {
            WEBUI_NAME = "Rig";
            WEBUI_URL = "https://rig.moose-hoki.ts.net";
            # Settings come from here on every start; changes made in the admin panel don't stick.
            ENABLE_PERSISTENT_CONFIG = "False";

            # Sign-in is the Tailscale identity. Only Tailscale Serve can reach the port, from the
            # network and from this machine (system/tailscale-only.nix), so the header can't be
            # forged. The first user becomes the admin.
            WEBUI_AUTH_TRUSTED_EMAIL_HEADER = "Tailscale-User-Login";
            WEBUI_AUTH_TRUSTED_NAME_HEADER = "Tailscale-User-Name";
            # Which pages may talk to it. Its own default is any, and as there's no password, every
            # website open in Ryan's browser could then use the chat, and the vault, in their name.
            # The second is the laptop's rig-chat-proxy (home/laptop/rig-ai.nix).
            CORS_ALLOW_ORIGIN = "https://rig.moose-hoki.ts.net;http://127.0.0.1:8081";

            OLLAMA_BASE_URL = "http://127.0.0.1:${toString config.services.ollama.port}";
            ENABLE_OPENAI_API = "False";
            DEFAULT_MODELS = "chat:latest"; # Ollama names carry the tag

            ENABLE_WEB_SEARCH = "True";
            WEB_SEARCH_ENGINE = "searxng";
            SEARXNG_QUERY_URL = "http://127.0.0.1:${toString searxPort}/search?q=<query>";
            WEB_SEARCH_RESULT_COUNT = "5";

            # For files attached to a chat: embeddings on the GPU through Ollama (no Hugging Face download).
            RAG_EMBEDDING_ENGINE = "ollama";
            RAG_EMBEDDING_MODEL = "qwen3-embedding:0.6b";
            # merge tiny Markdown sections into real chunks (else lone "> " lines win searches)
            CHUNK_MIN_SIZE_TARGET = "400";
            RAG_TOP_K = "8";

            # A plain chat screen: no starter prompts, follow-up suggestions, rating buttons or
            # side features (notes, calendar, automations, status).
            DEFAULT_PROMPT_SUGGESTIONS = "[]";
            ENABLE_FOLLOW_UP_GENERATION = "False";
            ENABLE_MESSAGE_RATING = "False";
            ENABLE_NOTES = "False";
            ENABLE_CALENDAR = "False";
            ENABLE_AUTOMATIONS = "False";
            ENABLE_USER_STATUS = "False";

            # Every model gets web search (on by default; the model decides when to search), the
            # tools below.
            DEFAULT_MODEL_METADATA = builtins.toJSON {
                capabilities.web_search = true;
                defaultFeatureIds = [ "web_search" ];
                toolIds = [
                    "server:mcp:vault"
                    "server:mcp:site"
                ];
            };
            TOOL_SERVER_CONNECTIONS = builtins.toJSON [
                {
                    type = "mcp";
                    url = "http://127.0.0.1:8765/mcp"; # vault/default.nix
                    auth_type = "none";
                    key = "";
                    config.enable = true;
                    info = {
                        id = "vault";
                        name = "Vault";
                        description = "Search, read and edit the Obsidian vault";
                    };
                }
                {
                    type = "mcp";
                    url = "http://127.0.0.1:${toString toolsPort}/mcp";
                    auth_type = "none";
                    key = "";
                    config.enable = true;
                    info = {
                        id = "site";
                        name = "Notes, files and courses";
                        description = "Search class notes and everything in Cosmo; UMich catalog, prerequisites and plan checks";
                    };
                }
            ];

            ENABLE_VERSION_UPDATE_CHECK = "False";
            ENABLE_COMMUNITY_SHARING = "False";
            ANONYMIZED_TELEMETRY = "False";
            DO_NOT_TRACK = "True";
            SCARF_NO_ANALYTICS = "True";
        };
    };

    # Its admin can have it run Python, and it reads pages off the internet. So it gets to what it uses
    # here and nothing else: not Syncthing's settings, not the house (system/home-walls.nix). The walls
    # make a fixed user with this name, and systemd takes that one instead of a dynamic one.
    rig.walls.open-webui = [
        config.services.ollama.port
        searxPort
        toolsPort
        8765 # the vault's tools
    ];

    # The website as tools for the chat models: its search over notes and files, and the course
    # planner. The token ("Chat's search" in Cosmo, Account, Access) can search and nothing else.
    sops.secrets.chat-search-token.restartUnits = [ "chat-tools.service" ];
    systemd.services.open-webui.description = lib.mkForce "Chat with the local models (Open WebUI)";
    systemd.services.searx.description = lib.mkForce "Web search for the chat (SearXNG)";

    systemd.services.chat-tools = {
        description = "What the chat models can look up on peckhamr.com (MCP)";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [
            "network-online.target"
            "peckhamr.service"
        ];
        before = [ "open-webui.service" ];
        environment = {
            CHAT_TOOLS_PORT = toString toolsPort;
            # The site runs on this machine (front-door.nix): skip the trip out through Cloudflare.
            SITE_URL = "http://127.0.0.1:3000";
            SEARCH_TOKEN_FILE = "%d/search-token";
        };
        serviceConfig = {
            ExecStart = "${
                pkgs.python3.withPackages (ps: [
                    ps.mcp
                    ps.uvicorn
                ])
            }/bin/python ${./chat_tools.py}";
            LoadCredential = "search-token:${config.sops.secrets.chat-search-token.path}";
            DynamicUser = true;
            Restart = "always";
            RestartSec = 5;
        };
    };

    services.searx = {
        enable = true;
        redisCreateLocally = true; # rate-limit and cache storage
        # SEARX_SECRET_KEY=... (secrets/rig.yaml, searxng-env)
        environmentFile = config.sops.secrets.searxng-env.path;
        settings = {
            general.instance_name = "rig search";
            server = {
                bind_address = "127.0.0.1";
                port = searxPort;
                secret_key = "$SEARX_SECRET_KEY";
                limiter = false; # only Open WebUI uses it
                public_instance = false;
                image_proxy = false;
            };
            # Open WebUI reads JSON results.
            search.formats = [
                "html"
                "json"
            ];
        };
    };
    sops.secrets.searxng-env = { };

    # https://rig.<tailnet>.ts.net -> Open WebUI. Serve config lives in tailscaled's state;
    # this makes sure it's there after a reset.
    systemd.services.tailscale-serve-webui = {
        description = "Serve Open WebUI on the tailnet over HTTPS";
        wantedBy = [ "multi-user.target" ];
        wants = [ "tailscaled.service" ];
        after = [
            "tailscaled.service"
            "open-webui.service"
        ];
        path = [ config.services.tailscale.package ];
        serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
        };
        script = ''
            for _ in $(seq 60); do
                tailscale status >/dev/null 2>&1 && break
                sleep 2
            done
            tailscale serve --bg --https=443 http://127.0.0.1:${toString webuiPort}
            tailscale serve --http=8081 off 2>/dev/null || true # removed 2026-12-23
        '';
    };

}
