# Game streaming: Sunshine on the rig, Moonlight on the laptop and phone, over Tailscale.
#
# The rig has no monitor, so the 4090 gets a virtual one: DP-1 is forced on with a
# made-up EDID that offers 2560x1600 at 120 Hz (the laptop's screen). A separate
# `gamer` user is logged into KDE Plasma automatically; Sunshine runs in that session
# and Steam games run as that user, away from ryan's files and the services.
#
# Sunshine's ports are not opened on the LAN. The firewall trusts tailscale0, so
# Moonlight reaches it only over Tailscale. Pairing: hosts/rig/README.md, "Game streaming".
{ config, pkgs, ... }:
let
    virtualOutput = "DP-1"; # an empty DisplayPort on the 4090 (card1)
    steam = config.programs.steam.package;
in
{
    # Virtual display. `cvt -r 2560 1600 120`. The driver reads the EDID once at boot,
    # so changing the mode needs a reboot.
    hardware.display = {
        edid.modelines."rig1600p120" = "552.75  2560 2608 2640 2720  1600 1603 1609 1694 +hsync -vsync";
        outputs.${virtualOutput} = {
            edid = "rig1600p120.bin";
            mode = "e"; # force it on although nothing is plugged in
        };
    };

    # The Ryzen's built-in GPU stays off. With it loaded, KWin renders the desktop on it and
    # only scans out on the 4090: Sunshine then captures a buffer the 4090 can't read
    # (black stream) and games take a slower path. Nothing on the rig needs it.
    boot.blacklistedKernelModules = [ "amdgpu" ];

    users.users.gamer = {
        isNormalUser = true;
        description = "Game streaming session";
        hashedPassword = "!"; # no password login at all; SDDM logs it in automatically
    };

    services.desktopManager.plasma6.enable = true;
    services.displayManager = {
        sddm = {
            enable = true;
            wayland.enable = true;
        };
        autoLogin = {
            enable = true;
            user = "gamer";
        };
        defaultSession = "plasma";
    };

    # `gamer` has no password, so a lock screen could never be unlocked; and a display
    # that powers off gives Sunshine nothing to capture. Turn both off for every user.
    environment.etc."xdg/kscreenlockerrc".text = ''
        [Daemon]
        Autolock=false
        LockOnResume=false
    '';
    environment.etc."xdg/powerdevilrc".text = ''
        [AC][Display]
        DimDisplayWhenIdle=false
        TurnOffDisplayWhenIdle=false

        [AC][SuspendAndShutdown]
        AutoSuspendAction=0
    '';

    # Game audio; Sunshine adds its own virtual sink for the stream.
    security.rtkit.enable = true;
    services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
    };

    programs.steam.enable = true; # also adds the udev rules for controllers

    services.sunshine = {
        enable = true;
        # Built with CUDA so it encodes with NVENC straight from the captured frame.
        # Without it, NVENC can't load libcuda and Sunshine falls back to Vulkan encoding
        # through system memory. Not in the binary cache, so it compiles on the laptop.
        package = pkgs.sunshine.override { cudaSupport = true; };
        autoStart = true; # a user service, started with gamer's Plasma session
        capSysAdmin = true; # needed for KMS screen capture
        openFirewall = false; # Tailscale only (tailscale0 is trusted)
        settings = {
            sunshine_name = "rig";
            capture = "kms";
            encoder = "nvenc";
            adapter_name = "/dev/dri/by-path/pci-0000:01:00.0-render"; # the 4090, not the iGPU
            # The settings page only trusts localhost; allow its Tailscale address too.
            csrf_allowed_origins = "https://100.101.139.22:47990";
        };
        applications.apps = [
            {
                name = "Desktop";
                image-path = "desktop.png";
            }
            {
                name = "Steam Big Picture";
                image-path = "steam.png";
                detached = [ "${pkgs.util-linux}/bin/setsid ${steam}/bin/steam steam://open/bigpicture" ];
                prep-cmd = [
                    {
                        do = "";
                        undo = "${pkgs.util-linux}/bin/setsid ${steam}/bin/steam steam://close/bigpicture";
                    }
                ];
            }
        ];
    };
}
