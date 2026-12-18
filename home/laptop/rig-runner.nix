# peckhamr.com rig runner (~/statikana/rig-runner): claims signed TeX-to-PDF jobs from
# peckhamr.com and compiles each one in a bubblewrap sandbox (no network, only its own folder).
# Secrets come from sops (modules/common/core/sops.nix): /run/secrets/rig-runner-{token,secret}.
# Logs: journalctl --user -u rig-runner. Self-test: rig-runner check (needs the same env).
{ inputs, pkgs, ... }:
let
    runner = inputs.rig-runner.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
{
    systemd.user.services.rig-runner = {
        Unit = {
            Description = "peckhamr.com rig runner (sandboxed TeX to PDF jobs)";
            After = [ "network-online.target" ];
        };
        Service = {
            Type = "simple";
            ExecStart = "${runner}/bin/rig-runner run";
            Environment = [
                "RIG_NAME=laptop"
                "RIG_TOKEN_FILE=/run/secrets/rig-runner-token"
                "RUNNER_SECRET_FILE=/run/secrets/rig-runner-secret"
                "RIG_WORK_DIR=%C/rig-runner"
                "RIG_LIMITER=systemd-user"
            ];
            Restart = "always";
            RestartSec = 10;
        };
        Install = {
            WantedBy = [ "default.target" ];
        };
    };
}
