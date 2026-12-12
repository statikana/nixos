# nixos

Flake-based NixOS + home-manager config for my ThinkPad P1 Gen 5 (`ryan-nixos`: i7-12700H, RTX A2000, Hyprland).

## Rebuild
- `reb` (alias for `./rebuild.sh`): nixfmt all `.nix` files, `nh os switch` (nom build view + nvd diff), then auto-commit and push. `reb-offline` skips the push.
- It needs sudo, so I run `reb` myself in a normal terminal. Don't suggest `! reb` or `! ~/nixos/rebuild.sh`: `!` has no TTY, so sudo can't prompt for a password. To check that something evaluates and builds without switching:
  `nix build .#nixosConfigurations.ryan-nixos.config.system.build.toplevel --no-link`
- New files must be git-tracked (or `git add -N`) for the flake to see them.

## Layout
- `modules/`: system modules, auto-imported by `lib/import-tree.nix` (any `.nix` file; `dir/default.nix` imports the directory as one unit; names starting with `_` are skipped)
- `home/`: home-manager profile for ryan, auto-imported the same way
- `home/scripts/`: shell scripts for waybar, power, fan, DNS, etc.
- `pkgs/`: custom packages, exposed through the overlay in `modules/software/overlays.nix`
- `secrets/secrets.yaml`: sops-encrypted (see `modules/core/sops.nix`); recipients in `.sops.yaml`

## Rules
- Everything declarative: changes go in this repo, never as stray files on the live system.
- List every installed program explicitly in `modules/software/packages.nix` (system) or `home/packages.nix` (desktop session), even when a `programs.*` module would install it anyway.
- Secrets never go in plain text. Add them with `sops secrets/secrets.yaml` and reference them via `sops.secrets.<name>`.
- Lint with `statix check .` and `deadnix .`.
- Prefer existing nixpkgs packages; check with `nix-locate` or `, <cmd>` before writing a derivation.
