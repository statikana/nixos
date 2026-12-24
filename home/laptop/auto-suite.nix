{ ... }:
{
    systemd.user.services = {
        auto-cosmo-daemon = {
            Unit = {
                Description = "Auto Suite Cosmo Bridge & Note Inbox Daemon (port 8766)";
                After = [ "network-online.target" ];
            };
            Service = {
                Type = "simple";
                WorkingDirectory = "/home/ryan/Documents/auto";
                ExecStart = "/home/ryan/Documents/auto/lecture/.venv/bin/python /home/ryan/Documents/auto/bridge/bridge_server.py --port 8766 --no-window";
                Restart = "always";
                RestartSec = 5;
            };
            Install = {
                WantedBy = [ "default.target" ];
            };
        };
    };
}
