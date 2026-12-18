# Written by hand ahead of the install for an AM5 desktop (what nixos-generate-config
# would produce, minus file systems, which come from disk.nix). On install day, compare
# with `nixos-generate-config --no-filesystems --show-hardware-config` on the rig and
# add any module it lists that's missing here.
{
    config,
    lib,
    modulesPath,
    ...
}:
{
    imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

    boot.initrd.availableKernelModules = [
        "nvme"
        "xhci_pci"
        "ahci"
        "thunderbolt"
        "usbhid"
        "usb_storage"
        "sd_mod"
    ];
    boot.kernelModules = [ "kvm-amd" ];

    # firmware for the CPU, Wi-Fi and Ethernet chips (enabled by not-detected.nix)
    hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;

    nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
