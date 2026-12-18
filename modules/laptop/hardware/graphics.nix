# thanks evan :)

{
    pkgs,
    config,
    ...
}:

let
    # run one app on the dGPU; also undoes the "AMD only" EGL/Vulkan hiding from
    # hypr/env.lua, which NixOS's built-in offload command wouldn't
    nvidia-offload = pkgs.lib.hiPrio (
        pkgs.writeShellScriptBin "nvidia-offload" ''
            export __NV_PRIME_RENDER_OFFLOAD=1
            export __NV_PRIME_RENDER_OFFLOAD_PROVIDER=NVIDIA-G0
            export __GLX_VENDOR_LIBRARY_NAME=nvidia
            export __VK_LAYER_NV_optimus=NVIDIA_only
            export __EGL_VENDOR_LIBRARY_FILENAMES=/run/opengl-driver/share/glvnd/egl_vendor.d/10_nvidia.json
            export LIBVA_DRIVER_NAME=nvidia
            unset VK_DRIVER_FILES
            exec "$@"
        ''
    );

    # Driver pin and nvidia-smi workaround, shared with the rig.
    nv = import ../../../lib/nvidia.nix { inherit pkgs config; };
    nvidia-smi-fixed = nv.smiFixed;
in
{
    # Enable OpenGL + Intel Iris Xe VA-API / QuickSync hardware video decoding
    hardware.graphics = {
        enable = true;
        extraPackages = with pkgs; [
            intel-media-driver
            vpl-gpu-rt
        ];
    };

    environment.systemPackages = [
        nvidia-offload
        nvidia-smi-fixed
    ];

    # Load nvidia driver for Xorg and Wayland
    services.xserver.videoDrivers = [ "nvidia" ];

    boot.kernelParams = [
        "nvidia.NVreg_DynamicPowerManagement=0x02"
        "nvidia.NVreg_EnableS0ixPowerManagement=1"
        "nvidia_drm.fbdev=0"
    ];

    services.udev.extraRules = ''
        # Use add|bind to ensure the rule hits regardless of module load timing
        ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{power/control}="auto", ATTR{power/autosuspend_delay_ms}="100"

        # let the power_ctl group pin the dGPU on/off runtime PM (Thunderbolt cast & GPU controls)
        ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x030000", RUN+="${pkgs.coreutils}/bin/chgrp power_ctl /sys%p/power/control", RUN+="${pkgs.coreutils}/bin/chmod g+w /sys%p/power/control"

        # stable paths for AQ_DRM_DEVICES (cardN numbering changes between boots)
        KERNEL=="card*", KERNELS=="0000:00:02.0", SUBSYSTEM=="drm", SUBSYSTEMS=="pci", SYMLINK+="dri/intel-igpu"
        KERNEL=="card*", KERNELS=="0000:01:00.0", SUBSYSTEM=="drm", SUBSYSTEMS=="pci", SYMLINK+="dri/nvidia-dgpu"
    '';

    environment.sessionVariables = {
        # Force the EGL and Vulkan loaders to use Mesa (Intel iGPU) by default so
        # desktop apps (hyprpaper, Electron, Steam, etc.) don't wake the dGPU;
        # use `nvidia-offload` to run an app on the RTX A2000.
        __EGL_VENDOR_LIBRARY_FILENAMES = "/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json";
        __GLX_VENDOR_LIBRARY_NAME = "mesa"; # Default to Mesa for GL apps
        VK_DRIVER_FILES = "/run/opengl-driver/share/vulkan/icd.d/intel_icd.x86_64.json:/run/opengl-driver-32/share/vulkan/icd.d/intel_icd.i686.json";
        LIBVA_DRIVER_NAME = "iHD";
        # Put Intel iGPU first for compositing, while still allowing external monitors wired to the dGPU
        AQ_DRM_DEVICES = "/dev/dri/intel-igpu:/dev/dri/nvidia-dgpu";
    };

    hardware.nvidia = {

        # Modesetting is required.

        powerManagement = {
            # Save/restore VRAM across suspend (NVreg_PreserveVideoMemoryAllocations).
            enable = true;
            # Fine-grained power management. Turns off GPU when not in use.
            # Only works on modern Nvidia GPUs (Turing or newer).
            finegrained = true;
            # Let the kernel drive NVIDIA suspend/resume (NVreg_UseKernelSuspendNotifiers)
            # instead of nvidia-suspend/resume.service, whose chvt to tty63 and back is
            # what wedged Hyprland when suspending with hyprlock up (see home/laptop/desktop/lock.nix).
            # Needs driver 595+ and the open kernel modules.
            kernelSuspendNotifier = true;
        };

        # Use the NVidia open source kernel module (not to be confused with the
        # independent third-party "nouveau" open source driver). NVIDIA recommends
        # it for Turing and newer (the RTX A2000 is Ampere), and kernelSuspendNotifier
        # above requires it.
        open = true;

        # Enable the Nvidia settings menu,
        # accessible via `nvidia-settings`.
        nvidiaSettings = true;
        # persistenced keeps the GPU initialized, which blocks fine-grained
        # runtime D3cold suspend above -- fine for headless/compute, wrong
        # for a laptop dGPU you want fully powered off when idle on battery
        nvidiaPersistenced = false;
        modesetting.enable = true;
        package = nv.driver; # pinned in lib/nvidia.nix

        prime = {
            # lspci -k | grep "Class 0300"
            # the formatting is picky
            offload = {
                enable = true;
                enableOffloadCmd = false; # custom `nvidia-offload` wrapper defined above
            };
            intelBusId = "PCI:0:2:0";
            nvidiaBusId = "PCI:0:1:0";
        };

    };
}
