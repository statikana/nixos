# Installing the rig

The runbook for putting NixOS on the rig next to Windows. Done on 2026-12-19; kept for a reinstall. Day-to-day use is in [README.md](README.md).

**Reinstalling:** rerun `install.sh`. It keeps the partitions and reuses the host key from `secrets/rig-install.yaml`, so the secrets still decrypt. To start the btrfs volume fresh, first wipe only `rig-nixos`: `wipefs -a /dev/disk/by-partlabel/rig-nixos`. Then restore the site's data ([operations.md](https://github.com/statikana/peckhamr.com/blob/master/docs/operations.md#data)).

| File | What |
| --- | --- |
| `install.sh` | Installs from the laptop over SSH to the installer USB |
| `disk.nix` | btrfs layout (disko), and the hard disk's mount |
| `hardware-configuration.nix` | Hand-written; matched the generated one on install day |
| `ssh_host_ed25519_key.pub` | The host key, generated ahead of time |
| `../../secrets/rig-install.yaml` | The host's private key and first password (ryan only) |

## Disk

Inside the ~700 GB of free space. Windows, the games volume and Windows' ESP stay as they are.
The last 50 GiB of the free block stays unallocated (`KEEP_FREE_GIB` in `install.sh`).

| Partition | Size | Holds |
| --- | --- | --- |
| `rig-esp` | 1 GiB | vfat `/boot`: systemd-boot and NixOS kernels |
| `rig-nixos` | rest minus 50 GiB | btrfs, zstd: `@root /`, `@nix`, `@home`, `@var-lib`, `@log`, `@srv-ml` (capped at 400 GiB), `@snapshots` |

The 4 TB hard disk isn't part of the install: `install.sh` and disko never touch it, so it survives a
reinstall. Next to Windows' `code` partition it has `rig-hdd` and `rig-hdd-2`, together one btrfs volume
(3.4 TiB) with one subvolume: `@peckhamr-files`, mounted at `/var/lib/peckhamr/files`. After a reinstall, only the site's
databases need restoring.

## Before you go (laptop)

1. Fill in the home Wi-Fi: `sops secrets/rig.yaml`, set `home-wifi` to

   ```
   HOME_WIFI_SSID=your network name
   HOME_WIFI_PSK=your password
   ```

   `install.sh` refuses to run until this is set. If the network is WPA3-only, change
   `key-mgmt` to `sae` in `modules/rig/system/networking.nix`.
2. Build the installer and write it to the spare USB stick (not the Ventoy one):

   ```
   nix build .#nixosConfigurations.rig-installer.config.system.build.isoImage
   sudo flash-usb result/iso/rig-installer.iso /dev/sdX
   ```

   It's the stock minimal installer plus the laptop's SSH key, mDNS (`rig-installer.local`),
   NetworkManager and the newest kernel (`hosts/rig-installer/default.nix`). `flash-usb`
   only writes to removable USB disks and refuses Ventoy sticks.
3. Make sure `nix build .#nixosConfigurations.rig.config.system.build.toplevel --no-link`
   still succeeds.

## In Windows on the rig

4. Back up anything you'd hate to lose. The script only adds partitions, but it's a disk edit.
5. BitLocker: Settings > Privacy & security > Device encryption. If it's on, save the
   recovery key (aka.ms/myrecoverykey). A boot-order change can ask for it once.
6. Turn off Fast Startup: Control Panel > Power Options > Choose what the power buttons do.
7. Optional: keep the hardware clock in UTC, like Linux, so Windows' clock isn't off after
   NixOS ran. In an admin terminal:
   `reg add "HKLM\System\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /d 1 /t REG_DWORD /f`
8. Disk Management: check the NVMe shows about 700 GB **Unallocated**. Leave it unallocated.

## BIOS

9. Secure Boot: **off** (NixOS's boot loader isn't signed). Windows games whose anti-cheat
   requires Secure Boot (Valorant, recent Battlefield and Call of Duty) won't start until
   lanzaboote is set up later.
10. Restore on AC power loss: **Power On**. Leave C-states and ASPM on; tune the fans quiet at idle.
11. Boot the USB stick from the boot menu.

## On the installer

12. Plug in Ethernet. Nothing to type on the rig if that works: the laptop finds it as
    `rig-installer.local`. Wi-Fi instead: run `nmtui` on the rig and pick your network.
13. Only if `rig-installer.local` doesn't resolve from the laptop: note the address with
    `ip -4 addr` on the rig and pass it to the script below.

## From the laptop, on the same network

14. `cd ~/nixos && hosts/rig/install.sh` (or `hosts/rig/install.sh <address>`). It
    prints the partition table and the free block it will use, and writes nothing until
    you type `yes`. It's safe to rerun after a failure.
15. Take out the USB stick and reboot (`ssh root@rig-installer.local reboot`). The rig boots NixOS
    by default ("Linux Boot Manager" is first in the boot order).

## After the first boot

16. `ssh ryan@<the rig's address>` (the router's client list, or `ip -4 addr` on the rig). SSH shows the host key's fingerprint; it must match
    `ssh-keygen -lf ~/nixos/hosts/rig/ssh_host_ed25519_key.pub`.
17. `sudo tailscale up --ssh` and open the link on the laptop. In the admin console, keep the
    machine name `rig`, turn off key expiry for it and allow it as exit node (its menu, "Edit
    route settings"). From then on, `ssh rig` works from
    anywhere, with the host key already pinned on the laptop.
18. Your sudo password: `sops -d --extract '["ryan-password"]' secrets/rig-install.yaml`.
    To change it: `mkpasswd -m yescrypt`, put the hash in `secrets/rig.yaml`
    (`ryan-password-hash`), then `reb-rig`.
19. Check the hardware config: `nixos-generate-config --no-filesystems --show-hardware-config`
    and add any kernel module it lists that `hardware-configuration.nix` lacks.
20. Test the Wi-Fi fallback: unplug Ethernet, `nmcli device status` shows Wi-Fi connected,
    and `ssh rig` still works. Plug it back in.
21. Check the watchdog and quota: `systemctl show -p RuntimeWatchdogUSec`,
    `sudo btrfs qgroup show -re /`.
