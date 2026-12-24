# peckhamr.com runs here: the SvelteKit site under Node (github.com/statikana/peckhamr.com,
# server/site/main.ts), since the 2026-12-23 move off Cloudflare Workers (the Cloudflare build was
# removed from the site repo the same day).
#
#   visitor -> peckhamr.com: the `peckhamr-edge` Worker (site repo, ops/edge; offline page when
#   the rig is down) -> origin.peckhamr.com -> Cloudflare Tunnel `rig` (cloudflared-rig below,
#   outbound only) -> peckhamr.service on 127.0.0.1:3000
#
# Data, all in /var/lib/peckhamr: db/{auth,drive,notes,magic}.sqlite (the former D1 databases;
# migrations apply on start), on the NVMe, and files/ (the former R2 bucket: note
# images, uploads, and the nightly SQL dumps under _backups/; read one with the site's
# scripts/fs-bucket-get.mjs), on the 4 TB hard disk (hosts/rig/disk.nix). The laptop copies it all daily (home/laptop/peckhamr-backup.nix).
# The service only answers Cloudflare traffic that comes through the edge Worker.
#
# Deploy a new site version: push it, then `npm run deploy` in the site repo (it runs
# `nix flake update peckhamr --refresh` here and reb-rig).
{
    inputs,
    pkgs,
    config,
    ...
}:
let
    port = 3000;
    nodejs = pkgs.nodejs_24;

    site = pkgs.buildNpmPackage {
        pname = "peckhamr-site";
        version = inputs.peckhamr.shortRev or "dirty";
        src = inputs.peckhamr;
        inherit nodejs;
        npmDeps = pkgs.importNpmLock { npmRoot = inputs.peckhamr; };
        inherit (pkgs.importNpmLock) npmConfigHook;
        # no postinstall downloads
        npmFlags = [ "--ignore-scripts" ];
        npmBuildScript = "build";
        installPhase = ''
            runHook preInstall
            npm prune --omit=dev --ignore-scripts
            mkdir -p $out/lib/peckhamr
            # migrations/: read at startup (src/lib/server/migrations.ts, relative to WorkingDirectory)
            cp -r build migrations package.json node_modules $out/lib/peckhamr/
            runHook postInstall
        '';
    };
in
{
    # modules/rig/files.nix runs another program from the same build
    _module.args.peckhamrSite = site;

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
        # files/ is a separate disk. Without it the site must not run: every Cosmo file would
        # look missing, and new ones would land on the wrong disk.
        unitConfig.RequiresMountsFor = [ "/var/lib/peckhamr/files" ];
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
            # For results from the rig runner, on this machine. From outside, Cloudflare stops at 100 MB,
            # and the site has its own limits for everything else.
            BODY_SIZE_LIMIT = "5G";
            RIG_ALERTS = "1"; # tell the owner's phone when something is wrong (status.nix gathers it)
            NODE_ENV = "production";
            PECKHAMR_VERSION = inputs.peckhamr.shortRev or "dirty"; # shown on /status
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

    # Cloudflare Tunnel `rig` (d226d665-582a-4675-a719-d8eb575c7556), outbound only: no ports
    # open at home. Its routing lives in Cloudflare (Zero Trust > Networks > Tunnels > rig):
    # origin.peckhamr.com -> http://127.0.0.1:3000, anything else -> 404.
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
