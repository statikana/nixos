# peckhamr.com, self-hosted: the SvelteKit site under Node instead of a Cloudflare Worker
# (github.com/statikana/peckhamr.com, server/site/main.ts). Its four databases are SQLite
# files and its file bucket is a folder, all under /var/lib/peckhamr.
#
# Stage 1 (now): a test copy on the tailnet only, at https://rig.moose-hoki.ts.net:8443,
# running on data copied from Cloudflare. The public site still runs on Cloudflare.
# Stage 2: the Cloudflare Tunnel `rig` (below) is connected but carries no traffic until DNS
# moves: peckhamr.com is still the Worker's custom domain. Left: offline page, cutover.
#
# Deploy a new version of the site: push it, then `nix flake update peckhamr --refresh` here
# (--refresh: Nix caches GitHub heads for a while) and reb-rig.
{
    inputs,
    pkgs,
    config,
    ...
}:
let
    port = 3000;
    testPort = 8443; # Tailscale Serve HTTPS port for the test copy
    nodejs = pkgs.nodejs_24;

    site = pkgs.buildNpmPackage {
        pname = "peckhamr-site";
        version = inputs.peckhamr.shortRev or "dirty";
        src = inputs.peckhamr;
        inherit nodejs;
        npmDeps = pkgs.importNpmLock { npmRoot = inputs.peckhamr; };
        inherit (pkgs.importNpmLock) npmConfigHook;
        # no postinstall downloads (wrangler's workerd isn't needed for the Node build)
        npmFlags = [ "--ignore-scripts" ];
        npmBuildScript = "build:node";
        installPhase = ''
            runHook preInstall
            npm prune --omit=dev --ignore-scripts
            mkdir -p $out/lib/peckhamr
            cp -r build package.json node_modules $out/lib/peckhamr/
            runHook postInstall
        '';
    };
in
{
    sops.secrets.peckhamr-env.restartUnits = [ "peckhamr.service" ];

    users.users.peckhamr = {
        isSystemUser = true;
        group = "peckhamr";
        home = "/var/lib/peckhamr";
    };
    users.groups.peckhamr = { };

    systemd.services.peckhamr = {
        description = "peckhamr.com (self-hosted SvelteKit site)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        environment = {
            PECKHAMR_DATA = "/var/lib/peckhamr";
            HOST = "127.0.0.1";
            PORT = toString port;
            # adapter-node reads the visitor's host and IP from headers the server sets itself,
            # or takes from the edge Worker once it has proven itself with ORIGIN_SECRET
            # (server/site/main.ts, ops/edge in the site repo).
            PROTOCOL_HEADER = "x-forwarded-proto";
            HOST_HEADER = "x-peckhamr-host";
            ADDRESS_HEADER = "x-peckhamr-client-ip";
            BODY_SIZE_LIMIT = "110M"; # Cloudflare's own request limit is 100 MB
            MAGIC_MODE = "cloudflare"; # Magic runs in-process here (no separate magic-backend)
            NODE_ENV = "production";
        };
        serviceConfig = {
            ExecStart = "${nodejs}/bin/node ${site}/lib/peckhamr/build/server.mjs";
            # GOOGLE_/GITHUB_CLIENT_ID and _SECRET, NOTES_SYNC_KEY, RIG_RUNNER_SECRET and ORIGIN_SECRET
            # (shared with the edge Worker): secrets/rig.yaml, peckhamr-env
            EnvironmentFile = config.sops.secrets.peckhamr-env.path;
            WorkingDirectory = "${site}/lib/peckhamr";
            User = "peckhamr";
            Group = "peckhamr";
            StateDirectory = "peckhamr";
            StateDirectoryMode = "0750";
            Restart = "always";
            RestartSec = 3;
            # hardening
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            ReadWritePaths = [ "/var/lib/peckhamr" ];
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectControlGroups = true;
            RestrictSUIDSGID = true;
        };
    };

    # The test copy: https://rig.moose-hoki.ts.net:8443 (tailnet only).
    systemd.services.tailscale-serve-peckhamr = {
        description = "Serve the peckhamr.com test copy on the tailnet";
        wantedBy = [ "multi-user.target" ];
        wants = [ "tailscaled.service" ];
        after = [
            "tailscaled.service"
            "peckhamr.service"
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
            tailscale serve --bg --https=${toString testPort} http://127.0.0.1:${toString port}
        '';
    };

    # Cloudflare Tunnel `rig` (d226d665-582a-4675-a719-d8eb575c7556), outbound only: no ports
    # open at home. It's managed in Cloudflare (Zero Trust > Networks > Tunnels); its routing,
    # set through the API: peckhamr.com -> http://127.0.0.1:3000, anything else -> 404.
    # Token: secrets/rig.yaml, cloudflared-token.
    sops.secrets.cloudflared-token.restartUnits = [ "cloudflared-rig.service" ];
    systemd.services.cloudflared-rig = {
        description = "Cloudflare Tunnel for peckhamr.com";
        wantedBy = [ "multi-user.target" ];
        after = [
            "network-online.target"
            "peckhamr.service"
        ];
        wants = [ "network-online.target" ];
        serviceConfig = {
            ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20241 run --token-file \${CREDENTIALS_DIRECTORY}/token";
            LoadCredential = "token:${config.sops.secrets.cloudflared-token.path}";
            DynamicUser = true;
            Restart = "always";
            RestartSec = 5;
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
        };
    };
}
