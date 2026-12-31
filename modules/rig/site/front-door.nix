# The rig's front door: Caddy on 127.0.0.1:3000, which gives each address on peckhamr.com to its own
# service, so one can restart, or break, without taking the others along.
#
#   cloudflared (website.nix), and programs here that talk to the site (runner.nix, chat.nix, deploy.nix)
#     -> front-door on 127.0.0.1:3000
#          /magic     Magic on 8787 (magic.nix), once it signs players in by itself. Until then the
#                     site passes it on, because it has to add who is asking
#          /courses   the course planner on 8788, once that's a service of its own
#          Ryan's     the private site on 3003 (website.nix): /cosmo, /status, the APIs, and whoever
#                     has a sign-in or a key
#          the rest   the public site on 3004 (public.nix), which has only what's published
#
# It also decides who may connect, by the rules of `admit` in the site's server/site/main.ts:
#   - What comes through Cloudflare must carry the edge Worker's secret (site repo, ops/edge). If it
#     doesn't, it's sent to https://peckhamr.com.
#   - What the Worker says about a visitor is passed on. From anyone else the same headers are
#     thrown away, and the connection itself counts.
#   - The secret stays here. Only the private site gets it, because it had it already and checks again: port
#     3003 is open to every program on the rig, just as 3000 always was.
#   - A service's answers are marked. The door's own errors aren't, so the Worker shows its offline
#     page when nobody answers.
# Tailscale has a door of its own, straight to the site (files.nix).
#
# The rules: _front-door-caddyfile.nix. Tried on a real Caddy: front_door_test.py.
# Logs: journalctl -u front-door, errors only.
{
    config,
    lib,
    pkgs,
    ...
}:
let
    cfg = config.rig.frontDoor;
    rules = pkgs.writeText "front-door.Caddyfile" (
        import ./_front-door-caddyfile.nix {
            inherit (cfg) magicSignsIn magicAuth coursesApart;
        }
    );
    # Mistakes show when the system is built, not when the door should open.
    caddyfile = pkgs.runCommand "front-door.Caddyfile" { nativeBuildInputs = [ pkgs.caddy ]; } ''
        HOME=$TMPDIR caddy validate --adapter caddyfile --config ${rules}
        cp ${rules} $out
    '';
in
{
    options.rig.frontDoor = {
        magicSignsIn = lib.mkEnableOption "sending /magic straight to Magic, except /magic/api/auth. Only once Magic knows its players without the site telling it";
        magicAuth = lib.mkEnableOption "sending /magic/api/auth to Magic too (with magicSignsIn)";
        coursesApart = lib.mkEnableOption "sending /courses to the course planner's own service";
    };

    config = {
        sops.secrets.peckhamr-env.restartUnits = [ "front-door.service" ];

        # The four services behind it and nothing else here (system/home-walls.nix): the ports
        # of _front-door-caddyfile.nix.
        rig.walls.front-door = [
            3003
            3004
            8787
            8788
        ];

        systemd.services.front-door = {
            description = "Front door of peckhamr.com on the rig (Caddy)";
            wantedBy = [ "multi-user.target" ];
            after = [ "network.target" ];
            before = [ "cloudflared-rig.service" ];
            environment.HOME = "/tmp"; # Caddy wants one, and has nothing to keep
            serviceConfig = {
                ExecStart = "${lib.getExe pkgs.caddy} run --adapter caddyfile --config ${caddyfile}";
                # Only ORIGIN_SECRET; the rest in that file is the site's business.
                EnvironmentFile = config.sops.secrets.peckhamr-env.path;
                UnsetEnvironment = [
                    "GITHUB_CLIENT_ID"
                    "GITHUB_CLIENT_SECRET"
                    "GOOGLE_CLIENT_ID"
                    "GOOGLE_CLIENT_SECRET"
                    "RIG_RUNNER_SECRET"
                ];
                User = "front-door";
                Group = "front-door";
                Restart = "always";
                RestartSec = 1;
                TimeoutStopSec = 15;
                # hardening
                IPAddressAllow = "localhost";
                IPAddressDeny = "any";
                RestrictAddressFamilies = [
                    "AF_INET"
                    "AF_UNIX"
                ];
                CapabilityBoundingSet = "";
                NoNewPrivileges = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                PrivateTmp = true;
                PrivateDevices = true;
                ProtectProc = "invisible";
                ProtectKernelTunables = true;
                ProtectKernelModules = true;
                ProtectKernelLogs = true;
                ProtectControlGroups = true;
                ProtectClock = true;
                ProtectHostname = true;
                RestrictNamespaces = true;
                RestrictSUIDSGID = true;
                LockPersonality = true;
                SystemCallArchitectures = "native";
                SystemCallFilter = [ "@system-service" ];
                InaccessiblePaths = [
                    "-/mnt"
                    "-/srv"
                ];
            };
            startLimitIntervalSec = 0; # never give up: everything public goes through here
        };
    };
}
