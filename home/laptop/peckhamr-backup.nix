# The only other copy of peckhamr.com's data (it lives only on the rig: modules/rig/website.nix).
# Once a day, when both machines are up, the laptop mirrors the rig's /var/lib/peckhamr to
# ~/backups/peckhamr, and Cosmo's folder, /srv/cosmo, to ~/backups/cosmo. The files/ part includes the site's nightly SQL dumps of every database
# (files/backups/<date>/, 30 days), which are the consistent restore points; the live db/*.sqlite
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
                        # Both are on the rig's hard disk. If it isn't mounted the folders are empty, and
                        # --delete would empty these copies too.
                        if ! ${pkgs.openssh}/bin/ssh -o BatchMode=yes root@rig 'mountpoint -q /var/lib/peckhamr/files && mountpoint -q /srv/cosmo && test -s /srv/cosmo/.cosmo'; then
                            echo "the rig's hard disk isn't mounted; keeping the last copies" >&2
                            exit 1
                        fi
                        mkdir -p "$HOME/backups/peckhamr" "$HOME/backups/cosmo"
                        copy() {
                            ${pkgs.rsync}/bin/rsync "$@" root@rig:/var/lib/peckhamr/ "$HOME/backups/peckhamr/"
                            ${pkgs.rsync}/bin/rsync "$@" --exclude=/.incoming root@rig:/srv/cosmo/ "$HOME/backups/cosmo/"
                        }
                        # Cosmo can hold far more than this laptop, and there is no other backup (Ryan's
                        # choice, 2026-12-23). Copy everything if that leaves 15 GB free here, else leave
                        # out the big files so the databases, notes and documents are always covered.
                        for max in "" 100M 10M; do
                            opts="-a --delete ''${max:+--max-size=$max}"
                            new=$(copy $opts -n --stats | ${pkgs.gawk}/bin/awk '/^Total transferred file size:/ { gsub(",", "", $5); n += $5 } END { printf "%.0f", n }')
                            free=$(df -B1 --output=avail "$HOME/backups" | tail -1)
                            if [ "$((free - new))" -ge 16106127360 ]; then
                                copy $opts
                                [ -z "$max" ] || echo "files over $max were left out: not enough room on this laptop"
                                du -sh "$HOME/backups/peckhamr" "$HOME/backups/cosmo"
                                exit 0
                            fi
                        done
                        echo "not copying: even the small files would leave this laptop under 15 GB free" >&2
                        exit 1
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
