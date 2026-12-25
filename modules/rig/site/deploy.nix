# peckhamr.com updates itself: every two minutes the rig asks GitHub for the newest master, and once
# its tests have passed builds it here and switches to it (peckhamr_deploy.py explains the rules).
# Nothing comes in from outside, and the site isn't part of this system's config: website.nix and
# files.nix run whatever the profile /nix/var/nix/profiles/peckhamr points at.
#
# By hand: `npm run deploy` in the site repo, or here `peckhamr-deploy now | rollback | status`.
# Logs: journalctl -u peckhamr-deploy. Copies of the databases from before the last three versions
# with migrations: /var/lib/peckhamr-deploy/databases.
{
    config,
    inputs,
    lib,
    pkgs,
    ...
}:
let
    build = pkgs.writeText "peckhamr-build.nix" ''
        { rev }:
        import ${./_peckhamr-site.nix} {
            pkgs = import ${inputs.nixpkgs} { system = "${pkgs.stdenv.hostPlatform.system}"; };
            src = fetchTree { type = "github"; owner = "statikana"; repo = "peckhamr.com"; inherit rev; };
            inherit rev;
        }
    '';
    deploy = pkgs.writeShellApplication {
        name = "peckhamr-deploy";
        runtimeInputs = [
            config.nix.package
            config.systemd.package
            pkgs.coreutils
            pkgs.git
        ];
        text = ''
            export DEPLOY_EXPR=${build}
            exec ${lib.getExe pkgs.python3} ${./peckhamr_deploy.py} "$@"
        '';
    };
in
{
    environment.systemPackages = [ deploy ];

    systemd.services.peckhamr-deploy = {
        description = "Put a new version of peckhamr.com live once its tests pass";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        # A rebuild of the rig must not cut a deploy short.
        restartIfChanged = false;
        environment.HOME = "/var/lib/peckhamr-deploy";
        serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe deploy;
            StateDirectory = "peckhamr-deploy";
            TimeoutStartSec = "30min";
            Nice = 10;
        };
    };
    systemd.timers.peckhamr-deploy = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "3min";
            OnUnitInactiveSec = "2min";
            AccuracySec = "10s";
        };
    };
}
