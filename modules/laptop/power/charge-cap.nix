# Runtime ThinkPad BAT0 charge-threshold switchers (Waybar power flyout,
# home/laptop/scripts/power/charge-cap.sh). TLP sets the 75-85% default at boot.
{ pkgs, ... }:
let
    sudo = import ../../../lib/sudo.nix;
in
{
    systemd.services = {
        charge-cap-conservation = {
            description = "ThinkPad BAT0 Charge Threshold: 85% Conservation (75-85%)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = pkgs.writeShellScript "charge-cap-conservation" ''
                    set -euo pipefail
                    # Lowering end threshold: write start BEFORE end so start < end always holds
                    printf "75\n" > /sys/class/power_supply/BAT0/charge_control_start_threshold
                    printf "85\n" > /sys/class/power_supply/BAT0/charge_control_end_threshold
                '';
            };
        };
        charge-cap-full = {
            description = "ThinkPad BAT0 Charge Threshold: 100% Full Charge (95-100%)";
            serviceConfig = {
                Type = "oneshot";
                ExecStart = pkgs.writeShellScript "charge-cap-full" ''
                    set -euo pipefail
                    # Raising end threshold: write end BEFORE start so start < end always holds
                    printf "100\n" > /sys/class/power_supply/BAT0/charge_control_end_threshold
                    printf "95\n" > /sys/class/power_supply/BAT0/charge_control_start_threshold
                '';
            };
        };
    };

    security.sudo.extraRules = [
        (sudo.allowSystemctl "power_ctl" [
            "start charge-cap-conservation.service"
            "start charge-cap-full.service"
        ])
    ];
}
