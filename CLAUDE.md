# nixos

Flake-based NixOS + home-manager config for two machines:
- `ryan-nixos`: ThinkPad P1 Gen 5 laptop (i7-12700H, RTX A2000, Hyprland)
- `rig`: the always-on home server (Ryzen 7 9850X3D, RTX 4090), headless, dual-boots with Windows. It runs peckhamr.com, the local AI (Ollama, Open WebUI) and game streaming. See `hosts/rig/README.md`.

## Rebuild
- `reb` (alias for `./rebuild.sh`): nixfmt all `.nix` files, `nh os build` (nom build view + nvd diff), switch through `nixos-deploy-system` (passwordless sudo, modules/common/core/deploy.nix), then auto-commit and push. `reb-offline` skips the push.
- Claude may run `reb` and `reb-rig` itself; neither prompts for a password. To check that something evaluates and builds without switching:
  `nix build .#nixosConfigurations.ryan-nixos.config.system.build.toplevel --no-link`
  (and `.#nixosConfigurations.rig...` for the rig). Build both after touching anything shared.
- `reb-rig` (`./rebuild.sh rig`): evaluate here, build on the rig itself (`--build-host`), and switch it as root over Tailscale SSH (no password).
- New files must be git-tracked (or `git add -N`) for the flake to see them.

## Layout
- `hosts/<host>/`: each machine's entry point (`ryan-nixos`, `rig`)
- `modules/common/`: system modules for every host; `modules/laptop/`, `modules/rig/`: one host only. Each tree is auto-imported by its `default.nix` via `lib/import-tree.nix` (any `.nix` file; `dir/default.nix` imports the directory as one unit; names starting with `_` are skipped)
- `home/common/`, `home/laptop/`: home-manager profile for ryan, same split
- `home/laptop/scripts/`: shell scripts for waybar, power, fan, DNS, etc.
- `lib/nvidia.nix`: the NVIDIA driver pin and nvidia-smi fix, shared by both hosts
- `pkgs/`: custom packages, exposed through the overlay in `modules/common/software/overlays.nix`
- `secrets/`: sops-encrypted (see `modules/common/core/sops.nix`); recipients per file in `.sops.yaml`. `secrets.yaml` shared, `rig.yaml` rig only, `rig-install.yaml` ryan only

## Rules
- Everything declarative: changes go in this repo, never as stray files on the live system.
- List every installed program explicitly in `modules/laptop/software/packages.nix` (system) or `home/laptop/packages.nix` (desktop session), even when a `programs.*` module would install it anyway. Rig packages go in `modules/rig/server.nix`.
- Put a module in `common/` only if it's right for both a laptop and a headless server.
- Secrets never go in plain text. Add them with `sops secrets/<file>.yaml` and reference them via `sops.secrets.<name>`.
- Lint with `statix check .` and `deadnix .`.
- Prefer existing nixpkgs packages; check with `nix-locate` or `, <cmd>` before writing a derivation.
