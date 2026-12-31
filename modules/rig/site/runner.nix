# peckhamr.com rig runner (~/statikana/rig-runner): claims signed jobs from the site (TeX, and
# Studio's conversions, transcripts and OCR) and runs each in a bubblewrap sandbox (no network, only
# its own folder). It runs here, next to the site (modules/rig/site/website.nix), and talks to it on localhost. Moved from the laptop on
# 2026-12-23; the service itself is the runner repo's NixOS module.
#
# Secrets: the shared secrets/secrets.yaml (readable by the laptop and the rig):
#   rig-runner-token   a peckhamr.com API token (pk_...) with the scope "runner": good for jobs only
#   rig-runner-secret  RUNNER_SECRET, the same value as RIG_RUNNER_SECRET in peckhamr-env
# Logs: journalctl -u rig-runner. Jobs: /var/lib/rig-runner/jobs.
{
    config,
    inputs,
    lib,
    ...
}:
let
    shared = {
        sopsFile = ../../../secrets/secrets.yaml;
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
        # Past Cloudflare, through the front door (front-door.nix), which serves local requests as they are.
        site = "http://127.0.0.1:3000";
        tokenFile = config.sops.secrets.rig-runner-token.path;
        secretFile = config.sops.secrets.rig-runner-secret.path;
        studio = {
            enable = true;
            busyFlag = "/run/rig-gpu/held"; # a game or a reservation has the GPU (gpu.nix)
        };
    };

    systemd.services.rig-runner = {
        description = lib.mkForce "Jobs for the site, each in a sandbox: TeX, Studio, notes, reading pages";
        after = [ "peckhamr.service" ];
        wants = [ "peckhamr.service" ];
    };
}
