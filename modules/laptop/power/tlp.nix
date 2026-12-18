{ ... }:
{
    services.power-profiles-daemon.enable = false;

    services.tlp = {
        enable = true;
        settings = {
            START_CHARGE_THRESH_BAT0 = 75;
            STOP_CHARGE_THRESH_BAT0 = 85;

            # cap power/thermals on battery only; AC keeps full turbo/115W
            CPU_SCALING_GOVERNOR_ON_AC = "powersave";
            CPU_SCALING_GOVERNOR_ON_BAT = "powersave";
            CPU_BOOST_ON_AC = 1;
            CPU_BOOST_ON_BAT = 0;
            CPU_HWP_DYN_BOOST_ON_AC = 1;
            CPU_HWP_DYN_BOOST_ON_BAT = 0;
            PLATFORM_PROFILE_ON_AC = "balanced";
            PLATFORM_PROFILE_ON_BAT = "low-power";
            CPU_ENERGY_PERF_POLICY_ON_AC = "balance_performance";
            CPU_ENERGY_PERF_POLICY_ON_BAT = "power";
            PCIE_ASPM_ON_AC = "default";
            PCIE_ASPM_ON_BAT = "powersupersave";
            RUNTIME_PM_ON_AC = "auto";
            RUNTIME_PM_ON_BAT = "auto";
            USB_AUTOSUSPEND = 1;
            WIFI_PWR_ON_AC = "off";
            WIFI_PWR_ON_BAT = "on";
            SOUND_POWER_SAVE_ON_AC = 1;
            SOUND_POWER_SAVE_ON_BAT = 1;
            SOUND_POWER_SAVE_CONTROLLER = "Y";
            NMI_WATCHDOG = 0;

            # Cap Intel Iris Xe iGPU boost on battery (RPn=100, RP1=300, RP0=1400)
            INTEL_GPU_MIN_FREQ_ON_AC = 100;
            INTEL_GPU_MAX_FREQ_ON_AC = 1400;
            INTEL_GPU_BOOST_FREQ_ON_AC = 1400;
            INTEL_GPU_MIN_FREQ_ON_BAT = 100;
            INTEL_GPU_MAX_FREQ_ON_BAT = 600;
            INTEL_GPU_BOOST_FREQ_ON_BAT = 600;

            # TLP's MAX_LOST_WORK_SECS_ON_* sets vm.dirty_writeback_centisecs,
            # vm.dirty_expire_centisecs, and filesystem commit intervals so the
            # NVMe can batch writes and stay in deep APST sleep longer
            MAX_LOST_WORK_SECS_ON_AC = 15;
            MAX_LOST_WORK_SECS_ON_BAT = 60;
        };
    };

    # let power_ctl write the ACPI platform-profile knob for the Waybar power toggle
    systemd.tmpfiles.rules = [
        "z /sys/firmware/acpi/platform_profile 0664 root power_ctl -"
    ];
}
