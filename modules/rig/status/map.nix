# What there is on the rig: services, who runs them, their ports and who can reach those, timers,
# users and versions. For peckhamr.com/status/map/, and `rig-map` here for whoever works on it.
#
# Nothing in it is written by hand, so it can't be out of date. This file asks the configuration
# what it can say (which module a service is in, whom the firewall lets where), rig_map.py asks the
# running system the rest, every few minutes. A new service shows up by itself, with the
# `description` of its unit as what it is.
{
    config,
    options,
    inputs,
    lib,
    pkgs,
    ...
}:
let
    # Where definitions come from: this repo, and the ones with a NixOS module of their own.
    sources = {
        "" = inputs.self;
        rig-runner = inputs.rig-runner;
        courses = inputs.courses;
        da-check = inputs.da-check;
    };
    # "modules/rig/site/magic.nix", "da-check: module.nix", or null for one of nixpkgs' own.
    home =
        file:
        lib.findFirst (x: x != null) null (
            lib.mapAttrsToList (
                name: src:
                if lib.hasPrefix "${src}/" (toString file) then
                    lib.optionalString (name != "") "${name}: " + lib.removePrefix "${src}/" (toString file)
                else
                    null
            ) sources
        );
    # name -> the files that define it, for an option that's a set of named things. The one that says
    # what it is comes first, before those that add a line to it.
    definedIn =
        option:
        let
            all = lib.zipAttrs (
                lib.concatMap (
                    d:
                    lib.optionals (home d.file != null) (
                        map (n: {
                            ${n} = {
                                file = home d.file;
                                main = d.value.${n} ? description;
                            };
                        }) (lib.attrNames d.value)
                    )
                ) option.definitionsWithLocations
            );
        in
        lib.mapAttrs (
            _: ds:
            let
                by = lib.partition (d: d.main) ds;
            in
            lib.unique (map (d: d.file) (by.right ++ by.wrong))
        ) all;

    # `services.ollama.enable = true;` makes a unit too. Its name is mostly the same.
    unitOf = {
        openssh = "sshd";
        tailscale = "tailscaled";
    };
    enabled = lib.concatMapAttrs (
        name: o:
        let
            files = lib.filter (f: f != null) (map (d: home d.file) o.enable.definitionsWithLocations);
            found = builtins.tryEval (
                o ? enable && o.enable ? definitionsWithLocations && files != [ ] && config.services.${name}.enable
            );
        in
        lib.optionalAttrs (found.success && found.value) { ${unitOf.${name} or name} = lib.unique files; }
    ) (removeAttrs options.services [ "_module" ]);

    # The module that turns a service on says more than one that adds a line to it.
    modules = definedIn options.systemd.services // enabled;

    fw = config.networking.firewall;
    declared = {
        inherit modules;
        inherit (config.rig) walls;
        root_only = config.rig.tailscaleOnly;
        open_at_home = {
            tcp = fw.allowedTCPPorts;
            udp = fw.allowedUDPPorts;
        };
        users = lib.mapAttrs (
            name: files:
            let
                user = config.users.users.${name};
            in
            {
                inherit files;
                what = user.description;
                key = user.openssh.authorizedKeys.keys != [ ];
                groups = lib.unique ([ user.group ] ++ user.extraGroups);
            }
        ) (definedIn options.users.users);
        versions = {
            nixos = config.system.nixos.version;
            nvidia = config.hardware.nvidia.package.version;
        }
        // lib.mapAttrs (_: src: src.shortRev or "?") (removeAttrs sources [ "" ]);
    };
    script = ./rig_map.py;
in
{
    environment.systemPackages = [
        (pkgs.writeShellScriptBin "rig-map" ''exec ${pkgs.python3}/bin/python3 ${script} "$@"'')
    ];

    systemd.services.rig-map = {
        description = "Write down what there is on the rig";
        path = [
            config.services.tailscale.package
            pkgs.iproute2 # ss
            pkgs.systemd
        ];
        environment.RIG_MAP_DECLARED = pkgs.writeText "rig-map.json" (builtins.toJSON declared);
        serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 ${script} --write";
            RuntimeDirectory = "rig-status";
            RuntimeDirectoryMode = "0755";
            RuntimeDirectoryPreserve = true;
            Nice = 10;
        };
    };
    systemd.timers.rig-map = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
            OnBootSec = "2min";
            OnUnitActiveSec = "5min";
        };
    };
}
