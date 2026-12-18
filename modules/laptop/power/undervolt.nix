# Intel undervolt / RAPL power limits, plus runtime-switchable profiles that the
# Waybar power menu triggers via `sudo systemctl start undervolt-<mode>.service`
# (home/laptop/scripts/power/power-*.sh).
{ pkgs, lib, ... }:
let
    sudo = import ../../../lib/sudo.nix;

    # PL1 (sustained) / PL2 (boost) + PROCHOT + turbo per profile.
    # Note: undervolt's `--turbo 0` means turbo ENABLED.
    profiles = {
        performance = "--turbo 0 --temp 85 --power-limit-long 45 28 --power-limit-short 115 0.002";
        balanced = "--turbo 0 --temp 85 --temp-bat 65 --power-limit-long 35 28 --power-limit-short 65 0.002";
        saver = "--turbo 1 --temp 65 --power-limit-long 20 28 --power-limit-short 35 0.002";
    };

    mkProfileService = mode: args: {
        description = "Undervolt profile: ${mode}";
        serviceConfig = {
            Type = "oneshot";
            ExecStart = pkgs.writeShellScript "undervolt-${mode}" ''
                printf "${mode}\n" > /run/power-mode
                chmod 0644 /run/power-mode
                exec ${pkgs.undervolt}/bin/undervolt ${args}
            '';
        };
    };

    # Re-apply the active profile on wake from sleep
    restoreProfile = pkgs.writeShellScript "restore-undervolt-profile" ''
        mode=$(cat /run/power-mode 2>/dev/null || echo "")
        if [ -z "$mode" ]; then
            ac=$(cat /sys/class/power_supply/AC/online 2>/dev/null || echo 1)
            [ "$ac" = "0" ] && mode="saver" || mode="balanced"
        fi
        case "$mode" in
            performance|balanced|saver)
                /run/current-system/sw/bin/systemctl start "undervolt-$mode.service"
                ;;
            *)
                /run/current-system/sw/bin/systemctl start undervolt-balanced.service
                ;;
        esac
    '';
in
{
    services.undervolt = {
        # Note: leave `turbo` unset here so boot/resume doesn't pass `--turbo 1` (which
        # disables Intel Turbo Boost on AC); TLP and the profiles below manage turbo & PROCHOT.
        enable = true;

        # Keep PROCHOT above normal idle temps so it doesn't cause a thermal
        # interrupt storm across all 20 threads while RAPL caps power smoothly
        tempBat = 65; # target temp on battery
        temp = 85;

        # fuck u intel, just make better cpus
        # coreOffset = -150;
        # uncoreOffset = -150;

        gpuOffset = 0; # integrated GPU?

        # PL1 (sustained) / PL2 (boost) power limits, in watts
        p1 = {
            limit = 35;
            window = 28;
        };
        p2 = {
            limit = 65;
            window = 0.002;
        };
    };

    systemd.services =
        lib.mapAttrs' (
            mode: args: lib.nameValuePair "undervolt-${mode}" (mkProfileService mode args)
        ) profiles
        // {
            # Re-apply active profile on resume instead of clobbering turbo/limits with boot defaults
            undervolt-sleep.serviceConfig.ExecStop = lib.mkForce restoreProfile;
        };

    security.sudo.extraRules = [
        (sudo.allowSystemctl "power_ctl" (
            map (mode: "start undervolt-${mode}.service") (builtins.attrNames profiles)
        ))
    ];
}
