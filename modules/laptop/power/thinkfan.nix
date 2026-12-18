# ThinkFan with three runtime-switchable curves (auto / quiet / max).
#
# thinkfan always runs against /run/thinkfan-active.yaml, a symlink that
# thinkfan-<mode>.service repoints and then restarts thinkfan. Keeping thinkfan
# running in every mode stops the ThinkPad EC's 120s fan watchdog from resetting
# manual overrides, while `quiet` still keeps an emergency ceiling.
#
# home/laptop/scripts/fan/fan-status.sh parses `levels = [ ... ]` below as a fallback
# before the first rebuild, so keep it a literal list.
{
    config,
    pkgs,
    lib,
    ...
}:
let
    sudo = import ../../../lib/sudo.nix;

    # [fan level, step-down temperature, step-up temperature] list -> thinkfan YAML
    mkThinkfanYaml =
        name: levels:
        let
            levelsYaml = lib.concatMapStrings (
                level:
                "- - ${toString (builtins.elemAt level 0)}\n"
                + "  - ${toString (builtins.elemAt level 1)}\n"
                + "  - ${toString (builtins.elemAt level 2)}\n"
            ) levels;
        in
        pkgs.writeText "thinkfan-${name}.yaml" ''
            %YAML 1.1
            ---
            fans:
            - tpacpi: /proc/acpi/ibm/fan
            sensors:
            - tpacpi: /proc/acpi/ibm/thermal
            levels:
            ${levelsYaml}
        '';

    curves = {
        auto = mkThinkfanYaml "auto" config.services.thinkfan.levels;
        quiet = mkThinkfanYaml "quiet" [
            [
                0
                0
                68
            ]
            [
                1
                62
                76
            ]
            [
                3
                72
                84
            ]
            [
                7
                80
                90
            ]
            [
                "level disengaged"
                87
                255
            ]
        ];
        max = mkThinkfanYaml "max" [
            [
                "level disengaged"
                0
                255
            ]
        ];
    };

    descriptions = {
        auto = "auto";
        quiet = "quiet";
        max = "max (disengaged)";
    };

    mkSwitchService = mode: yamlFile: {
        description = "ThinkFan profile: ${descriptions.${mode}}";
        serviceConfig = {
            Type = "oneshot";
            ExecStart = pkgs.writeShellScript "switch-thinkfan-${mode}" ''
                set -e
                ln -sfn "${yamlFile}" /run/thinkfan-active.yaml
                printf "%s\n" "${mode}" > /run/fan-mode
                chmod 0644 /run/fan-mode
                /run/current-system/sw/bin/systemctl restart thinkfan.service
            '';
        };
    };
in
{
    services.thinkfan = {
        enable = true;

        sensors = [
            {
                type = "tpacpi";
                query = "/proc/acpi/ibm/thermal";
            }
        ];

        fans = [
            {
                type = "tpacpi";
                query = "/proc/acpi/ibm/fan";
            }
        ];

        # Default `auto` curve
        # [fan level, step-down temperature, step-up temperature]
        levels = [
            [
                0
                0
                48
            ]
            [
                1
                44
                54
            ]
            [
                2
                50
                60
            ]
            [
                3
                56
                65
            ]
            [
                6
                60
                72
            ]
            [
                7
                68
                85
            ]
            [
                "level disengaged"
                80
                255
            ] # disengaged = FLOOR IT
        ];
    };

    systemd.services =
        lib.mapAttrs' (mode: yaml: lib.nameValuePair "thinkfan-${mode}" (mkSwitchService mode yaml)) curves
        // {
            # Point thinkfan at the runtime-switchable profile symlink
            thinkfan.environment.THINKFAN_ARGS = lib.mkForce "-b0 -c /run/thinkfan-active.yaml";
        };

    systemd.tmpfiles.rules = [
        "L /run/thinkfan-active.yaml - - - - ${curves.auto}"
        "f /run/fan-mode 0644 root root - auto"
    ];

    # let fan_ctl drive the fan directly (fanctl, fan-status.sh)
    services.udev.extraRules = ''
        ACTION=="add|bind", SUBSYSTEM=="platform", DRIVER=="thinkpad_acpi", RUN+="${pkgs.coreutils}/bin/chgrp fan_ctl /proc/acpi/ibm/fan", RUN+="${pkgs.coreutils}/bin/chmod 0664 /proc/acpi/ibm/fan"
    '';

    security.sudo.extraRules = [
        (sudo.allowSystemctl "fan_ctl" (
            [
                "start thinkfan.service"
                "stop thinkfan.service"
                "restart thinkfan.service"
            ]
            ++ map (mode: "start thinkfan-${mode}.service") (builtins.attrNames curves)
        ))
    ];
}
