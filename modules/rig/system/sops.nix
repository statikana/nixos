# The rig's secrets (secrets/rig.yaml, readable by ryan and the rig only). Shared sops
# setup: modules/common/core/sops.nix. Also in rig.yaml, unused: restic-password
# (offsite backups, which Ryan decided against). The rig runner's secrets are in the shared
# secrets/secrets.yaml (modules/rig/site/runner.nix).
{ ... }:
{
    sops = {
        defaultSopsFile = ../../../secrets/rig.yaml;
        secrets = {
            ryan-password-hash.neededForUsers = true;
            home-wifi = { }; # root-only; read by NetworkManager-ensure-profiles
        };
    };
}
