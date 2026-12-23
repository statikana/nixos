# rig

The always-on home server: Ryzen 7 9850X3D, RTX 4090, 32 GB, one 4 TB NVMe shared with
Windows 11. The plan behind it is in Cosmo Drive, Homelab folder (`homelab-master-plan.md`,
`rig-setup-todo.md`).

## How it's laid out

| File | What |
| --- | --- |
| `default.nix` | host entry: imports `modules/common`, `modules/rig`, `home/common` |
| `disk.nix` | btrfs layout (disko), on two partitions NixOS adds next to Windows |
| `hardware-configuration.nix` | hand-written; check against the real one on install day |
| `ssh_host_ed25519_key.pub` | the rig's host key, generated ahead of time |
| `install.sh` | installs from the laptop over SSH to the installer USB |
| `../../modules/rig/` | boot, NVIDIA, networking, SSH, Tailscale, users, storage, server, gaming (Sunshine), local AI (`ml.nix`, `chat.nix`), peckhamr.com (`website.nix`) |
| `../../secrets/rig.yaml` | rig secrets (ryan + rig can read) |
| `../../secrets/rig-install.yaml` | the host's private key and ryan's first password (ryan only) |

Disk, inside the ~700 GB of free space. Windows, the games volume and Windows' ESP stay as they are.
The last 50 GiB of the free block stays unallocated (`KEEP_FREE_GIB` in `install.sh`).

| Partition | Size | Holds |
| --- | --- | --- |
| `rig-esp` | 1 GiB | vfat `/boot`: systemd-boot and NixOS kernels |
| `rig-nixos` | rest minus 50 GiB | btrfs, zstd: `@root /`, `@nix`, `@home`, `@var-lib`, `@log`, `@srv-ml` (capped at 400 GiB), `@snapshots` |

## Install day

### Before you go (laptop)

1. Fill in the home Wi-Fi: `sops secrets/rig.yaml`, set `home-wifi` to

   ```
   HOME_WIFI_SSID=your network name
   HOME_WIFI_PSK=your password
   ```

   `install.sh` refuses to run until this is set. If the network is WPA3-only, change
   `key-mgmt` to `sae` in `modules/rig/networking.nix`.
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

### In Windows on the rig

4. Back up anything you'd hate to lose. The script only adds partitions, but it's a disk edit.
5. BitLocker: Settings > Privacy & security > Device encryption. If it's on, save the
   recovery key (aka.ms/myrecoverykey). A boot-order change can ask for it once.
6. Turn off Fast Startup: Control Panel > Power Options > Choose what the power buttons do.
7. Optional: keep the hardware clock in UTC, like Linux, so Windows' clock isn't off after
   NixOS ran. In an admin terminal:
   `reg add "HKLM\System\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /d 1 /t REG_DWORD /f`
8. Disk Management: check the NVMe shows about 700 GB **Unallocated**. Leave it unallocated.

### BIOS

9. Secure Boot: **off** (NixOS's boot loader isn't signed). Windows games whose anti-cheat
   requires Secure Boot (Valorant, recent Battlefield and Call of Duty) won't start until
   lanzaboote is set up later.
10. Restore on AC power loss: **Power On**. Other settings: plan, "BIOS settings".
11. Boot the USB stick from the boot menu.

### On the installer

12. Plug in Ethernet. Nothing to type on the rig if that works: the laptop finds it as
    `rig-installer.local`. Wi-Fi instead: run `nmtui` on the rig and pick your network.
13. Only if `rig-installer.local` doesn't resolve from the laptop: note the address with
    `ip -4 addr` on the rig and pass it to the script below.

### From the laptop, on the same network

14. `cd ~/nixos && hosts/rig/install.sh` (or `hosts/rig/install.sh <address>`). It
    prints the partition table and the free block it will use, and writes nothing until
    you type `yes`. It's safe to rerun after a failure.
15. Take out the USB stick and reboot (`ssh root@rig-installer.local reboot`). The rig boots NixOS
    by default ("Linux Boot Manager" is first in the boot order).

### After the first boot

16. `ssh ryan@<the rig's address>` (the router's client list, or `ip -4 addr` on the rig). SSH shows the host key's fingerprint; it must match
    `ssh-keygen -lf ~/nixos/hosts/rig/ssh_host_ed25519_key.pub`.
17. `sudo tailscale up --ssh` and open the link on the laptop. In the admin console, keep the
    machine name `rig` and turn off key expiry for it. From then on, `ssh rig` works from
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

## What runs on it

| Service | Where | Module |
| --- | --- | --- |
| peckhamr.com | public, through the `peckhamr-edge` Worker and Cloudflare Tunnel `rig`; data in `/var/lib/peckhamr`, copied to the laptop daily | `website.nix` |
| Ollama | `:11434` on the tailnet; models `chat`, `coder`, `vault` (aliases defined in the module) | `ml.nix` |
| Open WebUI | https://rig.moose-hoki.ts.net (Tailscale Serve, sign-in by Tailscale identity); web search via SearXNG, `#vault` knowledge base, vault and course-planner tools | `chat.nix` |
| Auto Suite GPU jobs | lecture notes, note checks etc., started from the laptop over SSH (`Documents/auto/common/rig.py`) | `ml.nix` |
| Sunshine | game streaming over Tailscale (below); pauses Ollama while a stream runs | `gaming.nix`, `ml.nix` |

The site's own docs are in its repo (`~/statikana/peckhamr.com`, README and `ops/edge/README.md`).
Deploy a new site version from there with `npm run deploy`.

## Game streaming

Sunshine on the rig, Moonlight on the laptop (`moonlight-qt`) and phone, over Tailscale only
(`modules/rig/gaming.nix`). The rig has no monitor: DP-1 on the 4090 is forced on with a
virtual screen that copies the laptop panel (2560x1600 at 60 or 165 Hz; each stream picks the mode closest to what Moonlight asks for). A separate `gamer` user (no password) is logged into
KDE Plasma automatically; Steam and the games run as that user.

Pair a new device once:

1. Open Sunshine's settings page over Tailscale: https://100.101.139.22:47990 (self-signed
   certificate; the home network can't reach it). The first visit asks you to create the
   Sunshine login.
2. In Moonlight, add the host by the rig's Tailscale address (`100.101.139.22`). It shows
   a PIN; enter it on the settings page's PIN tab.
3. Pick "Desktop" or "Steam Big Picture". Log into Steam once in the desktop.

If the stream is black or Sunshine finds no display, check `ssh rig cat
/sys/class/drm/card1-DP-1/status` says `connected`. If NVIDIA ignored the virtual EDID,
the fallback is an HDMI dummy plug in HDMI-A-1. Sunshine's log:
`sudo machinectl shell gamer@ /run/current-system/sw/bin/journalctl --user -u sunshine`.

## Day to day

- **Deploy a change:** edit here on the laptop, then `reb-rig` (or `./rebuild.sh rig`). It
  evaluates here, builds on the rig, switches it as root over Tailscale SSH (no password),
  then commits and pushes like `reb`.
- **When it's off or in Windows:** peckhamr.com shows its offline page, Open WebUI and Ollama
  are unreachable, `opencode` falls back to the laptop's model, and Auto Suite jobs wait.
- **Boot Windows:** pick it from the BIOS boot menu. Afterwards, check the BIOS boot order
  still has "Linux Boot Manager" first. Windows updates sometimes move their own entry
  back to the top, and the rig would then start Windows after a power cut.
- **Reinstall:** rerun `install.sh`. It keeps the partitions and reuses the host key from
  `secrets/rig-install.yaml`, so the secrets still decrypt. To start the btrfs volume
  fresh, wipe only `rig-nixos` (`wipefs -a /dev/disk/by-partlabel/rig-nixos`) first.
