# nixos

My NixOS and home-manager config, one flake for two machines. Public for reference, and so I don't lose it when I inevitably break something.

| Host | What |
| --- | --- |
| `ryan-nixos` | ThinkPad P1 Gen 5 laptop: i7-12700H, RTX A2000, Hyprland |
| `rig` | Always-on home server: Ryzen 7 9850X3D, RTX 4090, headless. [What it runs](hosts/rig/README.md), [how it was installed](hosts/rig/INSTALL.md) |

## Commands

| Command | Does |
| --- | --- |
| `reb` | Format, build and switch the laptop, then commit and push |
| `reb-rig` | Same for the rig: evaluates here, builds there |
| `ship NAME` | Put another repo that runs on the rig live: test, push, update its pin, `reb-rig`. For `rig-runner`, `courses` and `da-check`. `ship magic` runs Magic's own `deploy.sh`, which needs no pin. Without a name: what waits to be shipped |
| `reb-offline` | `reb` without the push |
| `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link` | Check that a host builds, without switching |
| `nix build .#checks.x86_64-linux.rig-vpn -L` | Check in virtual machines that nothing gets out beside the rig's VPN. After touching it |
| `nix build .#checks.x86_64-linux.egress-lock -L` | Same for the laptop's lock, at every level |
| `statix check .` and `deadnix .` | Lint |
| `sops secrets/<file>.yaml` | Edit secrets |
| `ssh rig rig-map` | What there is on the rig, from the running system: services, ports, timers, users, versions |
| `docs-check --all` | What the docs of all my projects name and isn't there any more. `reb`, `reb-rig` and `ship` say it too |

`reb*` are aliases for [`rebuild.sh`](rebuild.sh), and `ship` for [`ship.sh`](ship.sh). None asks for a password. If another one is running, it waits its turn.

## Layout

| Path | Holds |
| --- | --- |
| `hosts/<host>/` | Each machine's entry point and hardware config |
| `modules/common/` | System config for both machines |
| `modules/laptop/`, `modules/rig/` | System config for one |
| `home/common/`, `home/laptop/` | home-manager config, same split |
| `home/laptop/scripts/` | Waybar, privacy, rig, power, fan and keybind scripts |
| `pkgs/` | Packages that aren't in nixpkgs |
| `lib/` | Helpers: auto-import, sudo rules, the shared NVIDIA driver pin |
| `secrets/` | sops-encrypted; `.sops.yaml` says who can read what |

Any `.nix` file under `modules/` or `home/` is imported automatically ([`lib/import-tree.nix`](lib/import-tree.nix)). A folder with a `default.nix` is imported as one unit, and names starting with `_` are skipped.

## Where things go

| Adding | Put it in |
| --- | --- |
| A system tool or app (laptop) | `modules/laptop/software/packages.nix` |
| A desktop-session tool | `home/laptop/packages.nix` |
| A tool on the rig | `modules/rig/system/toolbox.nix` |
| Something not in nixpkgs | A file in `pkgs/`, registered in `pkgs/default.nix` |
| A service | A new file in that machine's `modules/` folder |
| A secret | The right `secrets/*.yaml`, then `sops.secrets.<name>` in the module that uses it |

List every installed program explicitly, even when a `programs.*` module would pull it in.
