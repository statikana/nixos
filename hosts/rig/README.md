# rig

The always-on home server: Ryzen 7 9850X3D, RTX 4090, 32 GB, NixOS next to Windows 11. Headless; reach it with `ssh rig` (its login shell is fish).

- **What runs on it:** `rig-map` there, or peckhamr.com/status/map/. It's read from the running system: services with their module, ports and who can reach them, timers, users, versions. `rig-map magic` shows only what has that word in it.
- **How a part works and why:** the top of its module in [`modules/rig/`](../../modules/rig). `site/` is peckhamr.com and what it needs, `gpu/` local AI, the card's queue and games, `runs/` my own scripts, `vault/` my notes, `status/` health for the status page, `dev/` where the site and Magic are worked on, `settings/` the VPN and what can be changed while it runs, `system/` boot, network, disks and users.
- **When it's down:** [the site's operations page](https://github.com/statikana/peckhamr.com/blob/master/docs/operations.md#when-its-down).
- **Installing it again:** [INSTALL.md](INSTALL.md).
- **Plans, decisions and to-dos:** Cosmo, `Homelab/`.

## Day to day

| To | Do |
| --- | --- |
| Change the config | Edit on the laptop, then `reb-rig`. It builds on the rig, then commits and pushes |
| Undo that | On the rig as root: `nixos-rebuild switch --rollback` |
| Add a service strangers reach | Give it a user of its own and a line in `rig.walls` ([`home-walls.nix`](../../modules/rig/system/home-walls.nix)): what it may connect to here |
| Put rig-runner, the course planner or da-check live | Commit there, then `ship NAME` on the laptop. `ship` alone shows what waits |
| Put Magic live | `./deploy.sh` in magic-web. Undo: `magic-deploy rollback` |
| Put the site live | Push it. Undo: `peckhamr-deploy rollback`, which lasts until the next push |
| Swap a model or its context size | The `aliases` in [`ml.nix`](../../modules/rig/gpu/ml.nix) |
| Keep the 4090 free, or use it | `gpu --help` |
| Change what can be changed while it runs: VPN, power limits, services on or off | The Rig tab in the laptop's bar, or `ssh root@rig rig-config` |
| Sign the VPN in, or try another city | `ssh -t root@rig rig-vpn --help` |
| Send everything through home, on Wi-Fi you don't trust | Laptop: right-click the eye in the bar. Phone: Exit Node in the Tailscale app |
| Boot Windows | Pick it in the BIOS boot menu |

## Development

`ssh dev@rig`, then `work` for the site or `work magic-engine`: a tmux session that stays when you leave (Ctrl-b d). What a session there is told: [`sessions.md`](../../modules/rig/dev/sessions.md). What `dev` can't reach, and why: [`dev.nix`](../../modules/rig/dev/dev.nix). A newer Claude Code: `nix flake update nixpkgs-claude` here, then `reb-rig`. When the rig is off or broken, work on the laptop's clones.

## Game streaming

Sunshine here, Moonlight on the laptop (`moonlight-qt`) or phone, over Tailscale only ([`gaming.nix`](../../modules/rig/gpu/gaming.nix)). Pair a new device once:

1. Open https://100.101.139.22:47990 (Sunshine's settings; self-signed certificate, tailnet only).
2. In Moonlight, add the host `100.101.139.22`. It shows a PIN.
3. Enter the PIN on the settings page's PIN tab, then pick "Desktop" or "Steam Big Picture".

A black stream, or no display found: `cat /sys/class/drm/card*-DP-1/status` should say `connected`. If not, use an HDMI dummy plug. Anything else: `sudo machinectl shell gamer@ /run/current-system/sw/bin/journalctl --user -u sunshine`.
