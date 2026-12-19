# Installer USB for the rig: the stock minimal installer plus what it takes to reach it
# from the laptop with no typing on the rig:
#   - the laptop's SSH key for root and nixos (no `passwd` step)
#   - shows up as rig-installer.local on the home network (mDNS)
#   - NetworkManager, so Wi-Fi is just `nmtui` if Ethernet isn't plugged in
#   - the newest kernel, for recent Wi-Fi and 5 GbE chips on AM5 boards
# Build: nix build .#nixosConfigurations.rig-installer.config.system.build.isoImage
{
    lib,
    modulesPath,
    pkgs,
    ...
}:
let
    keys = import ../../lib/ssh-keys.nix;
in
{
    imports = [ (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix") ];

    image.baseName = lib.mkForce "rig-installer";
    networking.hostName = "rig-installer";

    boot.kernelPackages = pkgs.linuxPackages_latest;
    boot.supportedFilesystems.zfs = lib.mkForce false; # ZFS often lags the newest kernel
    hardware.enableRedistributableFirmware = true;

    # NetworkManager drives Wi-Fi through wpa_supplicant (its module turns on
    # networking.wireless in D-Bus mode). Don't force networking.wireless off.
    networking.networkmanager.enable = true;

    services.avahi = {
        enable = true;
        nssmdns4 = true;
        openFirewall = true;
        settings.publish = {
            disable-publishing = false;
            publish-addresses = true;
        };
    };

    services.openssh.settings.PermitRootLogin = lib.mkForce "prohibit-password";
    users.users.root.openssh.authorizedKeys.keys = [ keys.laptop ];
    users.users.nixos.openssh.authorizedKeys.keys = [ keys.laptop ];

    environment.systemPackages = with pkgs; [
        gptfdisk
        btrfs-progs
        pciutils
        usbutils
    ];

    nix.settings.experimental-features = [
        "nix-command"
        "flakes"
    ];
}
