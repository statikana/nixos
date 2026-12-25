# Who has the 4090: games and reservations first, local AI and the site's jobs with what's left.
# `gpu` (on the rig: gpu, gpu reserve 3h, gpu run CMD) and its guard are rig_gpu.py, which says how
# it works. Whoever has to step aside looks at /run/rig-gpu/held (runner.nix), and what only a
# game should hold up at /run/rig-gpu/game (peckhamr_deploy.py, rig_speed.py).
{ config, pkgs, ... }:
let
    gpu = pkgs.writeShellScriptBin "gpu" ''
        exec ${pkgs.python3}/bin/python3 ${./rig_gpu.py} "$@"
    '';
in
{
    environment.systemPackages = [ gpu ];

    # Who may ask for it: ryan on the command line, and the site for the owner (/status).
    users.groups.rig-gpu.members = [
        "ryan"
        "peckhamr"
    ];
    systemd.tmpfiles.rules = [
        "d /run/rig-gpu 0755 root root -"
        "d /run/rig-gpu/ask 2775 root rig-gpu -"
    ];

    systemd.services.rig-gpu = {
        description = "Give the GPU to games and reservations first";
        wantedBy = [ "multi-user.target" ];
        after = [ "ollama.service" ];
        path = [
            pkgs.systemd
            config.hardware.nvidia.package.bin # nvidia-smi
        ];
        serviceConfig = {
            ExecStart = "${gpu}/bin/gpu guard";
            Restart = "always";
            RestartSec = 5;
        };
    };
}
