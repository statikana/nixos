# nixos

Flake config for the laptop (`ryan-nixos`) and the home server (`rig`). The rig is in `hosts/rig/README.md`. Hosts, commands, layout and where things go:

@README.md

## Rules
- Everything is declarative: changes go in this repo, never as stray files on the live system.
- You may run `reb`, `reb-rig` and `ship` yourself; none asks for a password. They commit and push on success. Build both hosts after touching anything shared.
- New files must be git-tracked (or `git add -N`) before the flake sees them.
- Put a module in `common/` only if it's right for both a laptop and a headless server.
- No GPU or model work on the laptop's A2000. It belongs on the rig.
- Prefer nixpkgs packages; check with `nix-locate` or `, <cmd>` before writing a derivation.
- Secrets never go in plain text. This repo is public.

## Docs
Update these in the same change: a new command or folder in `README.md`, a new rig service in `hosts/rig/README.md`. Plans and to-dos go in Cosmo `Homelab/` (`cosmo` skill). A module's own comments explain its why.
