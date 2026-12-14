# Encrypted secrets with sops-nix. Secrets live in ../../secrets/secrets.yaml,
# encrypted for the recipients in ../../.sops.yaml:
#   - this machine's SSH host key (decrypts at activation)
#   - ryan's age key in ~/.config/sops/age/keys.txt (edits with `sops`)
#
# Add a secret:
#   sops secrets/secrets.yaml                  # add `my-token: value`
#   sops.secrets.my-token = { owner = "ryan"; }; # below; readable at /run/secrets/my-token
{ inputs, ... }:
{
    imports = [ inputs.sops-nix.nixosModules.sops ];

    sops = {
        defaultSopsFile = ../../secrets/secrets.yaml;
        age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

        secrets = {
            # peckhamr.com rig runner (home/rig-runner.nix): API token (pk_...) and the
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
