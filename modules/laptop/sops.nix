# The laptop's secrets (secrets/secrets.yaml). Shared sops setup: modules/common/core/sops.nix.
{ ... }:
{
    sops = {
        defaultSopsFile = ../../secrets/secrets.yaml;

        secrets = {
            # peckhamr.com rig runner: API token (pk_...) and the job-signing secret (same value
            # as the site's RIG_RUNNER_SECRET). The service runs on the rig (modules/rig/runner.nix);
            # these copies are for running `rig-runner check` / `once` here by hand.
            rig-runner-token = {
                owner = "ryan";
            };
            rig-runner-secret = {
                owner = "ryan";
            };
            # The owner key for the `cosmo` command (the site's NOTES_SYNC_KEY).
            cosmo-key = {
                owner = "ryan";
            };
        };
    };
}
