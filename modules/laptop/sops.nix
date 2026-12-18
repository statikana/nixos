# The laptop's secrets (secrets/secrets.yaml). Shared sops setup: modules/common/core/sops.nix.
{ ... }:
{
    sops = {
        defaultSopsFile = ../../secrets/secrets.yaml;

        secrets = {
            # peckhamr.com rig runner (home/laptop/rig-runner.nix): API token (pk_...) and the
            # job-signing secret (same value as the Worker's RIG_RUNNER_SECRET).
            rig-runner-token = {
                owner = "ryan";
            };
            rig-runner-secret = {
                owner = "ryan";
            };
        };
    };
}
