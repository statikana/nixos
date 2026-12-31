# Always-on server behavior: never sleep, keep logs bounded, tools for the hardware and the secrets on
# hand. Everyday tools: toolbox.nix.
{ config, pkgs, ... }:
{
    systemd.targets = {
        sleep.enable = false;
        suspend.enable = false;
        hibernate.enable = false;
        hybrid-sleep.enable = false;
    };

    services.journald.settings.Journal.SystemMaxUse = "2G";

    environment.systemPackages = with pkgs; [
        pciutils
        usbutils
        lm_sensors
        smartmontools
        efibootmgr
        btrfs-progs
        sops
        age
        ssh-to-age
        config.services.ollama.package # the CLI, same build as the service (modules/rig/gpu/ml.nix)
    ];
}
