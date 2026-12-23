# Offsite copy of peckhamr.com's data (it lives only on the rig: modules/rig/website.nix).
# Once a day, when both machines are up, the laptop mirrors the rig's /var/lib/peckhamr to
# ~/backups/peckhamr. The files/ part includes the site's nightly SQL dumps of every database
# (_backups/d1/<date>/, 30 days), which are the consistent restore points; the live db/*.sqlite
# copies can be mid-write. Restore: see "Backups" in the site repo's README.
{ pkgs, ... }:
{
    systemd.user = {
        services.peckhamr-backup = {
            Unit = {
                Description = "Copy peckhamr.com's data from the rig";
                After = [ "network-online.target" ];
            };
            Service = {
                Type = "oneshot";
                ExecStart = toString (
                    pkgs.writeShellScript "peckhamr-backup" ''
                        set -eu
                        if ! ${pkgs.openssh}/bin/ssh -o ConnectTimeout=10 -o BatchMode=yes root@rig true 2>/dev/null; then
                            echo "rig unreachable; trying again next time"
                            exit 0
                        fi
                        mkdir -p "$HOME/backups/peckhamr"
                        ${pkgs.rsync}/bin/rsync -a --delete root@rig:/var/lib/peckhamr/ "$HOME/backups/peckhamr/"
                        du -sh "$HOME/backups/peckhamr"
                    ''
                );
            };
        };
        timers.peckhamr-backup = {
            Unit.Description = "Copy peckhamr.com's data from the rig daily";
            Timer = {
                OnCalendar = "daily";
                OnBootSec = "15min";
                Persistent = true;
                RandomizedDelaySec = "30min";
            };
            Install.WantedBy = [ "timers.target" ];
        };
    };
}
