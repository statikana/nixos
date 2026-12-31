# rig

The always-on home server: Ryzen 7 9850X3D, RTX 4090, 32 GB, NixOS next to Windows 11. Headless; reach it with `ssh rig` (its login shell is fish).

Installing or reinstalling it: [INSTALL.md](INSTALL.md). Plans, decisions and to-dos: Cosmo Drive, `Homelab/`.

## What runs on it

Modules are in `modules/rig/`: `site/` (peckhamr.com and what it needs), `gpu/` (local AI, the card's queue, games), `vault/`, `status/` (health for the status page), `dev/` (where the site and Magic are worked on) and `system/` (boot, network, disks, users).

| Service | Reach it at | Module | Logs |
| --- | --- | --- | --- |
| peckhamr.com | The public site, through a Cloudflare Tunnel. Its files are on the hard disk, its databases on the NVMe | `site/website.nix` | `journalctl -u peckhamr` |
| The front door (Caddy): gives each address on peckhamr.com to its own service, and turns away what didn't come through the edge Worker | `127.0.0.1:3000` on the rig | `site/front-door.nix` | `journalctl -u front-door` |
| rig-runner: TeX, Studio, note photos and lecture notes, sandboxed | Asks the site for jobs | `site/runner.nix` | `journalctl -u rig-runner` |
| The vault, `/srv/vault`: sync with the laptop, WebDAV for the phone, GitHub every 15 min, and the one service that writes notes | Tailnet | `vault/` | `journalctl -u vault-service` |
| Magic: Commander at peckhamr.com/magic | Through the site | `site/magic.nix` | `journalctl -u magic` |
| Ollama: `chat`, `coder`, `vault` models | `:11434` on the tailnet | `gpu/ml.nix` | `journalctl -u ollama` |
| Open WebUI: chat, web search, tools for notes, files, the vault and courses | https://rig.moose-hoki.ts.net (tailnet) | `gpu/chat.nix` | `journalctl -u open-webui` |
| Sunshine: game streaming | Moonlight, over Tailscale | `gpu/gaming.nix` | [below](#game-streaming) |
| Health for peckhamr.com/status | `/run/rig-status/status.json` | `status/status.nix` | `journalctl -u rig-status` |
| Phone notifications from other services, sent by the site | A file in `/run/rig-notices` | `status/notices.nix` | `journalctl -u peckhamr` |
| The user `dev`: Claude Code on peckhamr.com and Magic, walled off from the rest | [below](#development) | `dev/dev.nix` | `journalctl -u dev-limits` |
| da-check: a small hourly check (private repo) | On a timer | `da-check.nix` | `journalctl -u da-check` |

What answers the internet (the tunnel, the front door, the site, Magic, the planner) can't open connections to the house, the tailnet or other services here: [`system/home-walls.nix`](../../modules/rig/system/home-walls.nix). A new service that strangers reach gets a line there: `rig.walls.<its user> = [ ports ];`.

## Day to day

| To | Do |
| --- | --- |
| Deploy a config change | Edit here on the laptop, then `reb-rig`. It builds on the rig, then commits and pushes |
| Deploy rig-runner, the course planner or da-check | Commit there, then `ship NAME` on the laptop (`ship` alone shows what waits) |
| Deploy Magic | Commit, then `./deploy.sh` in magic-web, as `dev` on the rig or on the laptop (`ship magic`): tests and robots, then `magic-deploy`, which goes back by itself if Magic doesn't answer. By hand: `magic-deploy rollback` |
| Undo a config change | On the rig as root: `nixos-rebuild switch --rollback` |
| Deploy the site | Push to its `master`. It goes live by itself (`site/deploy.nix`, [operations.md](https://github.com/statikana/peckhamr.com/blob/master/docs/operations.md)) |
| Swap a model or its context size | The `aliases` block in `gpu/ml.nix`, then `reb-rig` |
| Boot Windows | Pick it in the BIOS boot menu |

After using Windows, check that "Linux Boot Manager" is still first in the BIOS boot order. Windows updates sometimes move their own entry to the top, and the rig would then start Windows after a power cut.

**While it's off or in Windows:** the site shows its offline page, chat is unreachable, `opencode` waits, and jobs from Studio and Cosmo stay queued. **While a game streams:** Ollama is stopped, and GPU jobs wait for the stream to end.

## Development

`ssh dev@rig`, then `work` for the site or `work magic-engine`: a tmux session that stays when you leave (Ctrl-b d). What `dev` can and can't reach, and why, is at the top of [`dev.nix`](../../modules/rig/dev/dev.nix).

- A development server needs a port from 3900 to 5999, and `--host` to be seen from the laptop or phone at `http://100.101.139.22:<port>`.
- Tools are the same for every user: [`system/toolbox.nix`](../../modules/rig/system/toolbox.nix). One that's missing: `nix run nixpkgs#NAME -- ARGS`.
- `dev-logs UNIT`, `dev-magic-reports`, `npm run deploy` and Magic's `./deploy.sh` work there. OKs for held versions, live SQL, `ship` and `reb-rig` are for the laptop.
- Cosmo's `Homelab` folder is at `~/Homelab`. The rest of Cosmo isn't there.
- Update Claude Code there: `nix flake update nixpkgs-claude` here, then `reb-rig`.
- When the rig is off or broken, work on the laptop's clones.

## Game streaming

Sunshine here, Moonlight on the laptop (`moonlight-qt`) or phone, over Tailscale only. The rig has no monitor: DP-1 is forced on with a virtual screen that copies the laptop's panel (2560x1600, 60 or 165 Hz). Games run as a separate `gamer` user that is logged into Plasma automatically.

Pair a new device once:

1. Open https://100.101.139.22:47990 (Sunshine's settings; self-signed certificate, tailnet only).
2. In Moonlight, add the host `100.101.139.22`. It shows a PIN.
3. Enter the PIN on the settings page's PIN tab, then pick "Desktop" or "Steam Big Picture".

| Problem | Check |
| --- | --- |
| Black stream, or no display found | `cat /sys/class/drm/card*-DP-1/status` should say `connected`. If not, use an HDMI dummy plug |
| Anything else | `sudo machinectl shell gamer@ /run/current-system/sw/bin/journalctl --user -u sunshine` |
