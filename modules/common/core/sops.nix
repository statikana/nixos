# Encrypted secrets with sops-nix, shared setup for every host. Each host picks
# its own file with sops.defaultSopsFile (recipients per file in ../../../.sops.yaml):
#   - the host's SSH host key decrypts at activation
#   - ryan's age key in ~/.config/sops/age/keys.txt edits with `sops`
#
# Add a secret:
#   sops secrets/<file>.yaml                     # add `my-token: value`
#   sops.secrets.my-token = { owner = "ryan"; }; # in the host's modules; at /run/secrets/my-token
{ inputs, ... }:
{
    imports = [ inputs.sops-nix.nixosModules.sops ];

    sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
}
