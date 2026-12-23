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
                ExecStart = "/home/ryan/Documents/auto/lecture/.venv/bin/python /home/ryan/Documents/auto/icloud-notes/image_manager_gui.py --port 8766 --no-window";
                Restart = "always";
                RestartSec = 5;
            };
            Install = {
                WantedBy = [ "default.target" ];
            };
        };

        obsidian-git-sync = {
            Unit = {
                Description = "Obsidian Vault Git Sync (statikana/obsidian)";
                After = [ "network-online.target" ];
            };
            Service = {
                Type = "oneshot";
                WorkingDirectory = "/home/ryan/obsidian/umich";
                ExecStart = "/home/ryan/Documents/auto/lecture/.venv/bin/python /home/ryan/Documents/auto/icloud-notes/obsidian_git_sync.py timer";
            };
        };
    };

    systemd.user.timers = {
        obsidian-git-sync = {
            Unit = {
                Description = "Run Obsidian Vault Git Sync every 15 minutes";
            };
            Timer = {
                OnBootSec = "2min";
                OnUnitActiveSec = "15min";
                Persistent = true;
            };
            Install = {
                WantedBy = [ "timers.target" ];
            };
        };
    };
}
