# peckhamr.com runs here: the SvelteKit site under Node (github.com/statikana/peckhamr.com,
# server/site/main.ts), since the 2026-12-23 move off Cloudflare Workers (the Cloudflare build was
# removed from the site repo the same day).
#
#   visitor -> peckhamr.com: the `peckhamr-edge` Worker (site repo, ops/edge; offline page when
#   the rig is down) -> origin.peckhamr.com -> Cloudflare Tunnel `rig` (cloudflared-rig below,
#   outbound only) -> front-door on 127.0.0.1:3000 (front-door.nix) -> peckhamr.service on 3003,
#   or for strangers the same program as peckhamr-public.service (public.nix)
#
# Data, all in /var/lib/peckhamr: db/{site,index}.sqlite (migrations apply on start), on
# the NVMe, and files/ (plain folders: note uploads, Studio jobs, uploads in progress, and the
# nightly SQL dumps under backups/), on the 4 TB hard disk (hosts/rig/disk.nix). The laptop copies it all daily (home/laptop/peckhamr-backup.nix).
# The service only answers Cloudflare traffic that comes through the edge Worker.
#
# New versions go live by themselves once pushed and tested: deploy.nix.
{
    pkgs,
    config,
    ...
}:
let
    port = 3003; # behind the front door, which has 3000
    nodejs = pkgs.nodejs_24;

    # The version that's live, put there by the updater (deploy.nix).
    site = "/nix/var/nix/profiles/peckhamr/lib/peckhamr";
in
{
    # modules/rig/site/files.nix runs another program from the same build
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
        # A fresh install has no version yet; the updater brings the first one and starts this.
        unitConfig.ConditionPathExists = "${site}/build/server.mjs";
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
            PUBLISH_TO = "/srv/public"; # what's published, for the public site (public.nix)
        };
        serviceConfig = {
            ExecStart = "${nodejs}/bin/node ${site}/build/server.mjs";
            # GOOGLE_/GITHUB_CLIENT_ID and _SECRET, RIG_RUNNER_SECRET and ORIGIN_SECRET
            # (shared with the edge Worker): secrets/rig.yaml, peckhamr-env
            EnvironmentFile = [
                config.sops.secrets.peckhamr-env.path
                "-${site}/version.env"
            ];
            WorkingDirectory = site;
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
            ReadWritePaths = [
                "/var/lib/peckhamr"
                "/srv/public"
                "-/run/rig-gpu/ask" # to reserve the GPU from /status (gpu.nix)
            ];
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectControlGroups = true;
            RestrictSUIDSGID = true;
        };
    };

    # Cloudflare Tunnel `rig` (d226d665-582a-4675-a719-d8eb575c7556), outbound only: no ports
    # open at home. Its routing lives in Cloudflare (Zero Trust > Networks > Tunnels > rig):
    # origin.peckhamr.com -> http://127.0.0.1:3000 (front-door.nix), anything else -> 404.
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
        # Names come through the VPN (settings/default.nix), and the site has to come up without it: then
        # it asks Cloudflare straight. Go's own lookups, because others go through nscd, which doesn't
        # see this file.
        environment.GODEBUG = "netdns=go";
        serviceConfig = {
            BindReadOnlyPaths = "${pkgs.writeText "resolv.conf" ''
                nameserver 100.100.100.100
                nameserver 1.1.1.1
                options timeout:2 attempts:2
            ''}:/etc/resolv.conf";
            ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20241 run --token-file \${CREDENTIALS_DIRECTORY}/token";
            LoadCredential = "token:${config.sops.secrets.cloudflared-token.path}";
            User = "cloudflared-rig";
            Group = "cloudflared-rig";
            Restart = "always";
            RestartSec = 5;
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            RestrictSUIDSGID = true;
            RemoveIPC = true;
        };
    };

    # What these two may connect to on this machine (system/home-walls.nix). Whoever changes the
    # tunnel's routes at Cloudflare still only gets to the front door.
    rig.walls = {
        peckhamr = [ config.services.ollama.port ];
        cloudflared-rig = [ 3000 ];
    };
}
