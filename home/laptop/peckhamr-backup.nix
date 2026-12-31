# The only other copy of peckhamr.com's data (it lives only on the rig: modules/rig/site/website.nix).
# Once a day, when both machines are up, the laptop mirrors the rig's /var/lib/peckhamr to
# ~/backups/peckhamr, and Cosmo's folder, /srv/cosmo, to ~/backups/cosmo. The files/ part includes
# the site's nightly SQL dumps of its database (files/backups/<date>/, 30 days), which are the
# consistent restore points; the live db/*.sqlite copies can be mid-write. It tells the site how it
# went (peckhamr.com/status/storage), which speaks up when it hasn't worked for five days.
# To put it back: scripts/restore.sh in the site repo.
{ pkgs, ... }:
let
    backup = pkgs.writeShellApplication {
        name = "peckhamr-backup";
        runtimeInputs = with pkgs; [
            openssh
            rsync
            gawk
            coreutils
            jq
            python3
        ];
        text = ''
            to="$HOME/backups"
            rig() { ssh -o ConnectTimeout=10 -o BatchMode=yes root@rig "$@"; }
            told=
            tell() { # JSON for the site; the copy counts even if this doesn't get through
                told=1
                python3 ${./scripts/cosmo}/cosmo.py api POST /cosmo/api "$1" >/dev/null || echo "couldn't tell the site" >&2
            }
            fail() {
                echo "$1" >&2
                tell "$(jq -nc --arg e "$1" '{action: "laptop_copy", error: $e}')"
                exit 1
            }
            # shellcheck disable=SC2329 # the trap below calls it
            finish() {
                local code=$?
                if [ "$code" != 0 ] && [ -z "$told" ]; then fail "it stopped halfway (code $code)"; fi
            }
            trap finish EXIT

            if ! rig true 2>/dev/null; then
                echo "rig unreachable; trying again next time"
                exit 0
            fi
            # Both are on the rig's hard disk. If it isn't mounted the folders are empty, and
            # --delete would empty these copies too.
            rig 'mountpoint -q /var/lib/peckhamr/files && mountpoint -q /srv/cosmo && test -s /srv/cosmo/.cosmo' ||
                fail "the rig's hard disk isn't mounted; the last copies stay"
            mkdir -p "$to/peckhamr" "$to/cosmo"
            # Not in the copy: what the job runner works on (whole recordings again, for a week) and
            # uploads still on their way.
            copy() {
                rsync "$@" --delete-excluded --exclude=/files/studio-jobs --exclude=/files/.parts --exclude=/files/.incoming root@rig:/var/lib/peckhamr/ "$to/peckhamr/"
                rsync "$@" --exclude=/.incoming root@rig:/srv/cosmo/ "$to/cosmo/"
            }
            free() { df -B1 --output=avail "$to" | tail -1; }
            # Cosmo can hold far more than this laptop, and there is no other backup (Ryan's
            # choice, 2026-12-23). Copy everything if that leaves 15 GB free here, else leave
            # out the big files so the databases, notes and documents are always covered.
            for over in 0 104857600 10485760; do
                opts=(-a --delete)
                [ "$over" = 0 ] || opts+=("--max-size=$over")
                new=$(copy "''${opts[@]}" -n --stats | awk '/^Total transferred file size:/ { gsub(",", "", $5); n += $5 } END { printf "%.0f", n }')
                if [ "$(($(free) - new))" -ge 16106127360 ]; then
                    copy "''${opts[@]}"
                    left_out=0
                    if [ "$over" != 0 ]; then
                        left_out=$(rig "find /var/lib/peckhamr /srv/cosmo -path /var/lib/peckhamr/files/studio-jobs -prune -o -type f -size +$((over / 1024))k -printf '%s\n'" | awk '{ n += $1 } END { printf "%.0f", n }')
                        echo "files over $((over / 1048576)) MB were left out: not enough room on this laptop"
                    fi
                    bytes=$(du -sc -B1 "$to/peckhamr" "$to/cosmo" | awk 'END { print $1 }')
                    tell "{\"action\": \"laptop_copy\", \"bytes\": $bytes, \"free\": $(free), \"over\": $over, \"left_out\": $left_out}"
                    echo "done: $((bytes / 1048576)) MB"
                    exit 0
                fi
            done
            fail "even the small files would leave the laptop under 15 GB free"
        '';
    };
in
{
    systemd.user = {
        services.peckhamr-backup = {
            Unit = {
                Description = "Copy peckhamr.com's data from the rig";
                After = [ "network-online.target" ];
            };
            Service = {
                Type = "oneshot";
                ExecStart = "${backup}/bin/peckhamr-backup";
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
