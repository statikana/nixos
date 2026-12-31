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
- When a rebuild of the rig restarts tailscaled, `reb-rig` loses its connection and exits with 255. The switch finishes there by itself: run it again to commit.
- `ssh rig` lands in fish: for a script, `ssh rig 'bash -s' < script`. Now and then Tailscale wants a check in the browser that only Ryan can do. Ask for it, don't work around it.
- The user `dev` on the rig is where sessions work on the site and Magic. Don't widen what it can reach without asking Ryan. A patch for this repo from a session there arrives in Cosmo's `Homelab/`; it couldn't try it, so do that here first.
- Secrets never go in plain text. This repo is public.

## Docs
Don't write down what can be looked up: `rig-map` lists what runs on the rig, with each unit's `description` as what it is, so give a new service a good one. Why it's like that goes in a comment at the top of its module, how to do something in a command with `--help`. A new command or folder gets a line in `README.md`. Plans and to-dos go in Cosmo `Homelab/` (`cosmo` skill). A rebuild ends with what the docs name and isn't there (`docs-check`): fix those.
