#!/usr/bin/env bash
# Installs NixOS on the rig from the laptop, over SSH to the NixOS installer USB.
# Usage (from ~/nixos, laptop and rig on the same network): hosts/rig/install.sh [installer address]
# The address defaults to rig-installer.local (the custom installer USB, hosts/rig-installer).
# Full runbook: hosts/rig/INSTALL.md.
#
# What it does, in order:
#   1. checks the secrets (home Wi-Fi filled in, host key decryptable)
#   2. builds the rig's system and disk script here on the laptop
#   3. checks root SSH (the custom installer already has the laptop's key; on a stock
#      installer it adds the key through the nixos user, asking its password once)
#   4. adds two partitions (rig-esp, rig-nixos) inside the largest free block of the
#      NVMe, leaving KEEP_FREE_GIB (50) unallocated at its end, after showing the table
#      and asking for "yes" (PARTITION_YES=1 answers it). Existing partitions (Windows,
#      games, Windows' ESP) are never changed. Skipped if both labels exist.
#   5. formats and mounts them with disko (format only touches empty partitions)
#   6. puts the pre-generated SSH host key in place, so sops-nix can decrypt on first boot
#   7. copies the system straight into /mnt and runs nixos-install
set -euo pipefail

IP=${1:-rig-installer.local}
cd "$(dirname "$0")/../.."
BUILD=.#nixosConfigurations.rig.config.system.build
MIN_FREE_GIB=500
KEEP_FREE_GIB=${KEEP_FREE_GIB:-50} # left unallocated at the end of the free block

SSH_OPTS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
export NIX_SSHOPTS="${SSH_OPTS[*]}"
r() { ssh "${SSH_OPTS[@]}" "root@$IP" "$@"; }
step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die() {
    printf '\033[31merror:\033[0m %s\n' "$*" >&2
    exit 1
}

step "1/7 Checking secrets"
wifi=$(sops -d --extract '["home-wifi"]' secrets/rig.yaml)
grep -q '^HOME_WIFI_SSID=.' <<<"$wifi" && grep -q '^HOME_WIFI_PSK=.' <<<"$wifi" ||
    die "home Wi-Fi isn't filled in. Run: sops secrets/rig.yaml (home-wifi: HOME_WIFI_SSID=... and HOME_WIFI_PSK=...)"
sops -d --extract '["rig-ssh-host-key"]' secrets/rig-install.yaml | ssh-keygen -y -f /dev/stdin |
    cut -d' ' -f2 | grep -qxF "$(cut -d' ' -f2 hosts/rig/ssh_host_ed25519_key.pub)" ||
    die "secrets/rig-install.yaml's host key doesn't match hosts/rig/ssh_host_ed25519_key.pub"
echo "ok"

step "2/7 Building the rig's system and disk script (on the laptop)"
SYSTEM=$(nix build "$BUILD.toplevel" --no-link --print-out-paths)
DISKO=$(nix build "$BUILD.formatMount" --no-link --print-out-paths)
echo "$SYSTEM"

step "3/7 Root access on the installer ($IP)"
if ! r true 2>/dev/null; then
    echo "No key login for root; adding the laptop's key through the nixos user (enter its passwd password)"
    ssh "${SSH_OPTS[@]}" "nixos@$IP" \
        'sudo install -d -m700 /root/.ssh && sudo tee /root/.ssh/authorized_keys >/dev/null' <~/.ssh/id_ed25519.pub
fi
r true && echo "ok"

step "4/7 Partitions"
if r 'test -e /dev/disk/by-partlabel/rig-esp && test -e /dev/disk/by-partlabel/rig-nixos'; then
    echo "rig-esp and rig-nixos already exist, keeping them"
else
    r 'test ! -e /dev/disk/by-partlabel/rig-esp && test ! -e /dev/disk/by-partlabel/rig-nixos' ||
        die "only one of rig-esp / rig-nixos exists. Look at it with: ssh root@$IP sgdisk -p <disk>"

    mapfile -t disks < <(r 'lsblk -dnpo NAME,TYPE,TRAN' | awk '$2=="disk" && $3=="nvme" {print $1}')
    DISK=${DISK:-}
    if [[ -z "$DISK" ]]; then
        [[ ${#disks[@]} -eq 1 ]] || die "found ${#disks[@]} NVMe disks (${disks[*]}). Rerun with DISK=/dev/... set"
        DISK=${disks[0]}
    fi

    r "sgdisk -p $DISK"
    first=$(r "sgdisk -f $DISK")
    last=$(r "sgdisk -E $DISK")
    ss=$(r "blockdev --getss $DISK")
    free_gib=$(((last - first + 1) * ss / 1024 / 1024 / 1024))
    echo
    echo "Largest free block on $DISK: ${free_gib} GiB (sectors $first to $last)"
    ((free_gib >= MIN_FREE_GIB)) || die "need at least ${MIN_FREE_GIB} GiB free; is the unallocated space still there?"
    echo "Plan: add rig-esp (1 GiB, EFI) and rig-nixos (~$((free_gib - 1 - KEEP_FREE_GIB)) GiB) in that block,"
    echo "leaving ${KEEP_FREE_GIB} GiB unallocated at its end."
    echo "Nothing else on the disk changes."
    if [[ "${PARTITION_YES:-}" == 1 ]]; then
        echo "PARTITION_YES=1, going ahead"
    else
        read -r -p "Type yes to write the two new partitions: " answer
        [[ "$answer" == "yes" ]] || die "stopped, nothing written"
    fi

    # partnum 0 = next free number; start 0 = start of the largest free block;
    # end -NG = N GiB before that block's end
    r "sgdisk -n 0:0:+1G -t 0:ef00 -c 0:rig-esp $DISK"
    r "sgdisk -n 0:0:-${KEEP_FREE_GIB}G -t 0:8300 -c 0:rig-nixos $DISK"
    r "partprobe $DISK; udevadm settle"
    r 'test -e /dev/disk/by-partlabel/rig-esp && test -e /dev/disk/by-partlabel/rig-nixos' ||
        die "partitions written but their labels didn't show up; reboot the installer and rerun"
    r "sgdisk -p $DISK"
fi

step "5/7 Formatting and mounting (disko)"
nix copy --no-check-sigs --to "ssh-ng://root@$IP" "$DISKO"
r "$DISKO/bin/disko-format-mount"
r 'findmnt -R /mnt -o TARGET,SOURCE,FSTYPE'

step "6/7 Installing the pre-generated SSH host key"
sops -d --extract '["rig-ssh-host-key"]' secrets/rig-install.yaml |
    r 'install -D -m600 /dev/stdin /mnt/etc/ssh/ssh_host_ed25519_key'
r 'install -D -m644 /dev/stdin /mnt/etc/ssh/ssh_host_ed25519_key.pub' <hosts/rig/ssh_host_ed25519_key.pub
echo "ok"

step "7/7 Copying the system to the rig's disk and installing"
nix copy --no-check-sigs --to "ssh://root@$IP?remote-store=local%3Froot=%2Fmnt" "$SYSTEM"
r "nixos-install --no-root-passwd --no-channel-copy --system $SYSTEM"

step "Done"
echo "Next: take out the USB stick and reboot (ssh root@$IP reboot)."
echo "Then follow 'After the first boot' in hosts/rig/INSTALL.md."
