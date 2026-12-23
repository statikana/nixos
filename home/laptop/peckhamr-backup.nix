# Offsite copy of peckhamr.com's data (it lives only on the rig: modules/rig/website.nix).
# Once a day, when both machines are up, the laptop mirrors the rig's /var/lib/peckhamr to
# ~/backups/peckhamr. The files/ part includes the site's nightly SQL dumps of every database
# (_backups/d1/<date>/, 30 days), which are the consistent restore points; the live db/*.sqlite
# copies can be mid-write. Restore: docs/operations.md in the site repo.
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
                        # files/ is its own disk on the rig. If it isn't mounted the folder is empty,
                        # and --delete would empty this copy too.
                        if ! ${pkgs.openssh}/bin/ssh -o BatchMode=yes root@rig mountpoint -q /var/lib/peckhamr/files; then
                            echo "the rig's hard disk isn't mounted at /var/lib/peckhamr/files; keeping the last copy" >&2
                            exit 1
                        fi
                        mkdir -p "$HOME/backups/peckhamr"
                        # Cosmo can hold far more than this laptop. Stop while there's still room to work.
                        new=$(${pkgs.rsync}/bin/rsync -an --delete --stats root@rig:/var/lib/peckhamr/ "$HOME/backups/peckhamr/" | ${pkgs.gnused}/bin/sed -n 's/^Total transferred file size: \([0-9,]*\).*/\1/p' | tr -d ,)
                        free=$(df -B1 --output=avail "$HOME/backups" | tail -1)
                        if [ "$((free - new))" -lt 16106127360 ]; then
                            echo "not copying: $((new / 1048576)) MB of new files would leave this laptop under 15 GB free" >&2
                            exit 1
                        fi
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
