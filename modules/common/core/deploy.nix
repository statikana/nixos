# Passwordless deploys, so `reb` / `reb-rig` (rebuild.sh) also work from non-interactive
# tools like Claude Code. rebuild.sh builds the system as ryan and then runs only this
# command as root; sudo lets ryan run it without a password.
#
# What that means: anyone who can write to ~/nixos (or log in as ryan) can switch this
# machine to a configuration of their choosing, which is root. It does not give ryan a
# passwordless shell or any other passwordless root command.
{ pkgs, ... }:
let
    deploy = pkgs.writeShellApplication {
        name = "nixos-deploy-system";
        runtimeInputs = [
            pkgs.nix
            pkgs.coreutils
            pkgs.systemd
        ];
        text = ''
            sys=$(readlink -f "''${1:?usage: nixos-deploy-system /nix/store/<hash>-nixos-system-<name>}")
            case "$sys" in
                /nix/store/*-nixos-system-*) ;;
                *)
                    echo "not a NixOS system closure: $sys" >&2
                    exit 1
                    ;;
            esac
            if [ ! -x "$sys/bin/switch-to-configuration" ]; then
                echo "no switch-to-configuration in $sys" >&2
                exit 1
            fi
            nix-env -p /nix/var/nix/profiles/system --set "$sys"
            # Same as nixos-rebuild: run the switch in its own unit, so it finishes even if
            # the SSH session that started it drops while sshd or tailscaled restart.
            exec systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --no-ask-password \
                --pipe --quiet --service-type=exec --unit=nixos-deploy-switch --wait \
                "$sys/bin/switch-to-configuration" switch
        '';
    };
in
{
    environment.systemPackages = [ deploy ];
    security.sudo.extraRules = [
        {
            users = [ "ryan" ];
            commands = [
                {
                    command = "/run/current-system/sw/bin/nixos-deploy-system";
                    options = [ "NOPASSWD" ];
                }
            ];
        }
    ];
}
