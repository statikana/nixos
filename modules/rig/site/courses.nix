# The UMich course planner at peckhamr.com/courses (github.com/statikana/courses): a service of its
# own, with no accounts, database or secrets. The front door sends /courses here (front-door.nix).
# The chat's planner tools use its API (gpu/chat_tools.py).
#
# To ship a new version: commit there, then `ship courses`.
{ inputs, pkgs, ... }:
let
    planner = import "${inputs.courses}/nix/package.nix" {
        inherit pkgs;
        src = inputs.courses;
        rev = inputs.courses.rev or "unknown";
    };
in
{
    rig.frontDoor.coursesApart = true;
    rig.walls.courses = [ ]; # it answers, and asks nobody (system/home-walls.nix)

    systemd.services.courses = {
        description = "UMich course planner at peckhamr.com/courses";
        wantedBy = [ "multi-user.target" ];
        environment = {
            NODE_ENV = "production";
            ORIGIN = "https://peckhamr.com";
        };
        serviceConfig = {
            ExecStart = "${pkgs.nodejs_24}/bin/node ${planner}/lib/courses/server.ts";
            User = "courses";
            Group = "courses";
            Restart = "always";
            RestartSec = 3;
            MemoryMax = "1G";
            # hardening
            IPAddressAllow = "localhost";
            IPAddressDeny = "any";
            CapabilityBoundingSet = "";
            NoNewPrivileges = true;
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectProc = "invisible";
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            RestrictSUIDSGID = true;
            InaccessiblePaths = [
                "-/mnt"
                "-/srv"
            ];
        };
    };
}
