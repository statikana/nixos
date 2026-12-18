# Boot and kernel. systemd-boot lives on the rig's own ESP (rig-esp, /boot); Windows
# keeps its own ESP and boot entry. Pick Windows from the BIOS boot menu.
#
# Watch out: a Windows update can move "Windows Boot Manager" back to first in the
# UEFI boot order. The rig then comes back up in Windows after a power cut. Check the
# order in the BIOS after booting Windows (or `efibootmgr` on NixOS).
{ pkgs, ... }:
{
    boot = {
        loader = {
            systemd-boot = {
                enable = true;
                configurationLimit = 10;
                editor = false; # no kernel-command-line editing at the boot menu
            };
            efi.canTouchEfiVariables = true; # puts "Linux Boot Manager" first in the boot order
            timeout = 3;
        };

        # Same LTS kernel as the laptop. Pinned: kernel and NVIDIA driver updates are the
        # likeliest thing to break the box, so they only change on purpose.
        kernelPackages = pkgs.linuxPackages_6_12;

        # AMD chipset hardware watchdog, used by systemd below
        kernelModules = [ "sp5100_tco" ];
    };

    # Reboot by itself if the system hangs (plan: Reliability, "System hangs").
    systemd.settings.Manager = {
        RuntimeWatchdogSec = "30s";
        RebootWatchdogSec = "10min";
    };
}
