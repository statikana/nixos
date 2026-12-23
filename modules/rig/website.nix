# peckhamr.com, self-hosted: the SvelteKit site under Node instead of a Cloudflare Worker
# (github.com/statikana/peckhamr.com, server/site/main.ts). Its four databases are SQLite
# files and its file bucket is a folder, all under /var/lib/peckhamr.
#
# Stage 1 (now): a test copy on the tailnet only, at https://rig.moose-hoki.ts.net:8443,
# running on data copied from Cloudflare. The public site still runs on Cloudflare.
# Stage 2: Cloudflare Tunnel for peckhamr.com, an offline page, the rest of the secrets, cutover.
#
# Deploy a new version of the site: push it, then `nix flake update peckhamr` here and reb-rig.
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
            # adapter-node: trust the proxy in front (Tailscale Serve now, Cloudflare Tunnel later)
            PROTOCOL_HEADER = "x-forwarded-proto";
            HOST_HEADER = "x-forwarded-host";
            ADDRESS_HEADER = "x-forwarded-for";
            XFF_DEPTH = "1";
            BODY_SIZE_LIMIT = "110M"; # Cloudflare's own request limit is 100 MB
            MAGIC_MODE = "cloudflare"; # Magic runs in-process here (no separate magic-backend)
            NODE_ENV = "production";
        };
        serviceConfig = {
            ExecStart = "${nodejs}/bin/node ${site}/lib/peckhamr/build/server.mjs";
            # GOOGLE_/GITHUB_CLIENT_ID and _SECRET, NOTES_SYNC_KEY (secrets/rig.yaml, peckhamr-env)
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
}
