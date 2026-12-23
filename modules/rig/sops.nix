# The rig's secrets (secrets/rig.yaml, readable by ryan and the rig only). Shared sops
# setup: modules/common/core/sops.nix. Also in rig.yaml, not used yet: restic-password
# (offsite backups). magic-proxy-secret is left over from the old Magic-only backend and can
# be deleted (`sops edit secrets/rig.yaml`). The rig runner's secrets are in the shared
# secrets/secrets.yaml (modules/rig/runner.nix).
{ ... }:
{
    sops = {
        defaultSopsFile = ../../secrets/rig.yaml;
        secrets = {
            ryan-password-hash.neededForUsers = true;
            home-wifi = { }; # root-only; read by NetworkManager-ensure-profiles
        };
    };
}
