# Game streaming: Sunshine on the rig, Moonlight on the laptop and phone, over Tailscale.
#
# The rig has no monitor, so the 4090 gets a virtual one: DP-1 is forced on with a copy
# of the laptop panel's EDID (2560x1600 at 60 and 165 Hz). Each stream switches it to the
# client's size and frame rate when the EDID has that mode. A separate
# `gamer` user is logged into KDE Plasma automatically; Sunshine runs in that session
# and Steam games run as that user, away from ryan's files and the services.
#
# Sunshine's ports are not opened on the LAN. The firewall trusts tailscale0, so
# Moonlight reaches it only over Tailscale. Pairing: hosts/rig/README.md, "Game streaming".
{ config, pkgs, ... }:
let
    virtualOutput = "DP-1"; # an empty DisplayPort on the 4090 (card1)
    steam = config.programs.steam.package;

    # The laptop panel's EDID (CSO 5643, from /sys/class/drm/card1-eDP-1/edid). Its 165 Hz
    # mode needs a 777 MHz pixel clock, over the 655 MHz a plain EDID timing can hold, so
    # it lives in a DisplayID block; a generated modeline can't express it.
    virtualEdid = pkgs.runCommand "rig-virtual-edid" { } ''
        install -Dm444 ${./laptop-panel.edid} $out/lib/firmware/edid/laptop-panel.bin
    '';

    # Before each stream: switch the virtual screen to the mode closest to what the client
    # asked for. Same size if the screen has it (else any), then the lowest refresh rate at
    # or above the client's, else the highest. A 120 fps client gets 165 Hz, a 60 fps phone
    # gets 60 Hz. kscreen-doctor accepts unknown modes silently, so pick from its list.
    displayMode = pkgs.writeShellScript "sunshine-display-mode" ''
        kd=${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor
        id=$($kd -j | ${pkgs.jq}/bin/jq -r \
            --arg o ${virtualOutput} \
            --argjson w "''${SUNSHINE_CLIENT_WIDTH:-0}" \
            --argjson h "''${SUNSHINE_CLIENT_HEIGHT:-0}" \
            --argjson f "''${SUNSHINE_CLIENT_FPS:-0}" '
            .outputs[] | select(.name == $o) | .modes as $all
            | [$all[] | select(.size.width == $w and .size.height == $h)]
            | (if length > 0 then . else $all end)
            | (map(select(.refreshRate >= $f - 0.5)) | sort_by(.refreshRate) | first)
              // (sort_by(.refreshRate) | last)
            | .id')
        [ -n "$id" ] && [ "$id" != null ] && $kd "output.${virtualOutput}.mode.$id"
        exit 0 # never block the stream over this
    '';
in
{
    # Virtual display. The driver reads the EDID once at boot, so a change needs a reboot.
    hardware.display = {
        edid.packages = [ virtualEdid ];
        outputs.${virtualOutput} = {
            edid = "laptop-panel.bin";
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
            global_prep_cmd = builtins.toJSON [
                {
                    do = "${displayMode}";
                    undo = "";
                }
            ];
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
