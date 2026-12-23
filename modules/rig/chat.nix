# Chat with the rig's models from the laptop or phone: https://rig.moose-hoki.ts.net
#
# Open WebUI listens on localhost only; Tailscale Serve puts it on the tailnet with HTTPS
# and tells it who is asking (Tailscale-User-Login), so there's no separate account or
# password. Web search goes through a private SearXNG on the rig. The vault (classes,
# backpack, career) is a knowledge base, `#vault` in a chat, kept in sync by the laptop
# (Documents/auto/common/vault_kb.py).
{ config, pkgs, ... }:
let
    webuiPort = 8080;
    searxPort = 8888;
    coursesPort = 8766;
    laptopIp = "100.125.70.51"; # ryan-nixos on the tailnet (fixed for the life of the node)
in
{
    services.open-webui = {
        enable = true;
        host = "127.0.0.1";
        port = webuiPort;
        environment = {
            WEBUI_NAME = "Rig";
            WEBUI_URL = "https://rig.moose-hoki.ts.net";
            # Settings come from here on every start; changes made in the admin panel don't stick.
            ENABLE_PERSISTENT_CONFIG = "False";

            # Sign-in is the Tailscale identity. Only Tailscale Serve can reach the port, so the
            # header can't be forged from the network. The first user becomes the admin.
            WEBUI_AUTH_TRUSTED_EMAIL_HEADER = "Tailscale-User-Login";
            WEBUI_AUTH_TRUSTED_NAME_HEADER = "Tailscale-User-Name";

            OLLAMA_BASE_URL = "http://127.0.0.1:${toString config.services.ollama.port}";
            ENABLE_OPENAI_API = "False";
            DEFAULT_MODELS = "chat:latest"; # Ollama names carry the tag

            ENABLE_WEB_SEARCH = "True";
            WEB_SEARCH_ENGINE = "searxng";
            SEARXNG_QUERY_URL = "http://127.0.0.1:${toString searxPort}/search?q=<query>";
            WEB_SEARCH_RESULT_COUNT = "5";

            # Knowledge base embeddings on the GPU through Ollama (no Hugging Face download).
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
            # vault tools (search, read and edit the real vault on the laptop,
            # home/laptop/vault_mcp.py; when the laptop is asleep a chat just says it couldn't
            # reach them) and the course planner tools (courses_mcp.py below).
            DEFAULT_MODEL_METADATA = builtins.toJSON {
                capabilities.web_search = true;
                defaultFeatureIds = [ "web_search" ];
                toolIds = [
                    "server:mcp:vault"
                    "server:mcp:courses"
                ];
            };
            TOOL_SERVER_CONNECTIONS = builtins.toJSON [
                {
                    type = "mcp";
                    url = "http://${laptopIp}:8765/mcp";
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
                    url = "http://127.0.0.1:${toString coursesPort}/mcp";
                    auth_type = "none";
                    key = "";
                    config.enable = true;
                    info = {
                        id = "courses";
                        name = "Course planner";
                        description = "UMich catalog, prerequisites and plan checks (peckhamr.com/courses)";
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

    # The course planner's public API (peckhamr.com/courses) as tools for the chat models.
    systemd.services.courses-mcp = {
        description = "Course planner tools for the chat models (MCP)";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [
            "network-online.target"
            "peckhamr.service"
        ];
        before = [ "open-webui.service" ];
        environment = {
            COURSES_MCP_PORT = toString coursesPort;
            # The site runs on this machine (website.nix): skip the trip out through Cloudflare.
            COURSES_API = "http://127.0.0.1:3000/courses/api";
        };
        serviceConfig = {
            ExecStart = "${
                pkgs.python3.withPackages (ps: [
                    ps.mcp
                    ps.uvicorn
                ])
            }/bin/python ${./courses_mcp.py}";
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
            tailscale serve --https=8443 off 2>/dev/null || true # peckhamr.com test copy, retired 2026-12-23
        '';
    };

}
