# `sudo flash-usb <iso> <disk>`: write an installer image to a USB stick, passwordless
# for ryan, but only to a removable USB disk and never to a Ventoy stick. Shows what's on
# the stick and asks for "yes" first (FLASH_USB_YES=1 skips the question).
{ pkgs, ... }:
let
    flashUsb = pkgs.writeShellApplication {
        name = "flash-usb";
        runtimeInputs = with pkgs; [
            coreutils
            util-linux
            gnugrep
            gawk
            diffutils
        ];
        text = ''
            iso=''${1:?usage: flash-usb <image.iso> <disk, e.g. /dev/sda>}
            dev=''${2:?usage: flash-usb <image.iso> <disk, e.g. /dev/sda>}
            die() { echo "flash-usb: $*" >&2; exit 1; }

            [[ -f "$iso" && "$iso" == *.iso ]] || die "$iso is not an .iso file"
            [[ -b "$dev" ]] || die "$dev is not a block device"
            [[ "$(lsblk -dno TYPE "$dev")" == disk ]] || die "$dev is a partition; give the whole disk"
            [[ "$(lsblk -dno TRAN "$dev")" == usb ]] || die "$dev is not a USB disk"
            [[ "$(lsblk -dno RM "$dev" | tr -d ' ')" == 1 ]] || die "$dev is not removable"
            size=$(lsblk -dbno SIZE "$dev")
            (( size <= 256 * 1024 ** 3 )) || die "$dev is over 256 GiB; refusing"
            if lsblk -no LABEL "$dev" | grep -qiE '^(ventoy|vtoyefi)$'; then
                die "$dev is a Ventoy stick; refusing"
            fi
            if lsblk -no MOUNTPOINTS "$dev" | grep -q .; then
                die "$dev has mounted partitions; unmount them first"
            fi

            echo "Target: $dev ($(lsblk -dno MODEL "$dev"), $((size / 1024 ** 3)) GiB)"
            lsblk -o NAME,SIZE,FSTYPE,LABEL "$dev"
            mnt=$(mktemp -d)
            for part in $(lsblk -lnpo NAME,TYPE "$dev" | awk '$2=="part"{print $1}'); do
                if mount -o ro "$part" "$mnt" 2>/dev/null; then
                    echo "--- files on $part:"
                    find "$mnt" -maxdepth 1 -mindepth 1 -printf '%M %10s  %f\n' | head -25
                    umount "$mnt"
                fi
            done
            rmdir "$mnt"
            echo "Image: $iso ($(du -h "$iso" | cut -f1))"

            if [[ "''${FLASH_USB_YES:-}" != 1 ]]; then
                read -r -p "Everything on $dev will be erased. Type yes to write: " answer
                [[ "$answer" == yes ]] || die "stopped, nothing written"
            fi
            dd if="$iso" of="$dev" bs=4M oflag=direct conv=fsync status=progress
            sync
            echo "Verifying..."
            cmp -n "$(stat -c %s "$iso")" "$iso" "$dev" && echo "Done: $dev matches $iso"
        '';
    };
in
{
    environment.systemPackages = [ flashUsb ];
    security.sudo.extraRules = [
        {
            users = [ "ryan" ];
            commands = [
                {
                    command = "/run/current-system/sw/bin/flash-usb";
                    options = [ "NOPASSWD" ];
                }
            ];
        }
    ];
}
