# Always-on server behavior: never sleep, keep logs bounded, admin tools on hand.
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
        git
        htop
        btop
        tmux
        pciutils
        usbutils
        lm_sensors
        smartmontools
        efibootmgr
        btrfs-progs
        sops
        age
        ssh-to-age
        # Auto Suite GPU jobs (modules/rig/ml.nix)
        rsync
        uv
        ffmpeg
        config.services.ollama.package # the CLI, same build as the service (modules/rig/ml.nix)
    ];
}
