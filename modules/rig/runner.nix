# peckhamr.com rig runner (~/statikana/rig-runner): claims signed TeX-to-PDF jobs from the site
# and compiles each in a bubblewrap sandbox (no network, only its own folder). It runs here, next
# to the site (modules/rig/website.nix), and talks to it on localhost. Moved from the laptop on
# 2026-12-23; the service itself is the runner repo's NixOS module.
#
# Secrets: the shared secrets/secrets.yaml (readable by the laptop and the rig):
#   rig-runner-token   a peckhamr.com API token (pk_...)
#   rig-runner-secret  RUNNER_SECRET, the same value as RIG_RUNNER_SECRET in peckhamr-env
# Logs: journalctl -u rig-runner. Jobs: /var/lib/rig-runner/jobs.
{ config, inputs, ... }:
let
    shared = {
        sopsFile = ../../secrets/secrets.yaml;
        restartUnits = [ "rig-runner.service" ];
    };
in
{
    imports = [ inputs.rig-runner.nixosModules.default ];

    sops.secrets = {
        rig-runner-token = shared;
        rig-runner-secret = shared;
    };

    services.rig-runner = {
        enable = true;
        name = "rig";
        # Straight to the site's Node server (server/site/main.ts serves local requests as they are).
        site = "http://127.0.0.1:3000";
        tokenFile = config.sops.secrets.rig-runner-token.path;
        secretFile = config.sops.secrets.rig-runner-secret.path;
    };

    systemd.services.rig-runner = {
        after = [ "peckhamr.service" ];
        wants = [ "peckhamr.service" ];
    };
}
