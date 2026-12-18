# The rig's secrets (secrets/rig.yaml, readable by ryan and the rig only). Shared sops
# setup: modules/common/core/sops.nix. Also in rig.yaml, declared when their services
# arrive: restic-password (offsite backups), magic-proxy-secret (Magic backend; set the
# same value on the Worker with `wrangler secret put MAGIC_PROXY_SECRET` at rollout step 7).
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
