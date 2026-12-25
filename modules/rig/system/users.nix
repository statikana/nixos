# Users are fully declarative here: no passwd, no useradd. ryan logs in over SSH with the
# laptop's key; the password (secrets/rig.yaml) is only for sudo and the local console.
# Its plaintext is in secrets/rig-install.yaml:
#   sops -d --extract '["ryan-password"]' secrets/rig-install.yaml
# To change it: mkpasswd -m yescrypt, then put the hash in rig.yaml (ryan-password-hash).
{ config, ... }:
{
    users.mutableUsers = false;

    users.users.ryan = {
        hashedPasswordFile = config.sops.secrets.ryan-password-hash.path;
        openssh.authorizedKeys.keys = [ (import ../../../lib/ssh-keys.nix).laptop ];
    };

    # lets the laptop deploy with nixos-rebuild --target-host (copies unsigned store paths)
    nix.settings.trusted-users = [
        "root"
        "@wheel"
    ];
}
