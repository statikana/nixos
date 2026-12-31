# This machine

You're on the rig, the home server that also runs the live site, as the walled-off user `dev`. This file comes from `modules/rig/dev/sessions.md` in https://github.com/statikana/nixos (public, not on this machine), and what's allowed and why is in `dev.nix` next to it. Something wrong here? Say so: it's changed on the laptop.

- **What there is:** `rig-map` lists the services, ports, timers, users and versions from the running system, `rig-map magic` only what has that word in it. Health and temperatures: `/run/rig-status/status.json`. Logs: `dev-logs` says for which units.
- **Not here:** the rest of Cosmo and the `cosmo` command, the vault, the live databases, `~/nixos`, `reb-rig`, `on-rig`, root, the rig's own services, and anything on the home network or Tailscale. Being refused is how it's meant to be: don't look for a way around it, say what Ryan needs to do on the laptop. That goes for `scripts/rig-sql.sh`, `scripts/restore.sh`, `DEPLOY_APPROVE=1`, `DEPLOY_SKIP_CI=1` and the edge Worker too.
- **Cosmo's `Homelab` folder is `~/Homelab`:** plans, to-dos, `magic-bugs.md`. Where something says `cosmo cat Homelab/x`, it's `~/Homelab/x`. Ryan edits them too, so read a file again right before changing it. Nothing secret goes in, and nothing from there goes in the public repos.
- **Site:** commit, push and `npm run deploy`, as its CLAUDE.md says.
- **Magic:** commit, then `./deploy.sh` in magic-web. It tests, pushes both repos and puts them live, and goes back by itself if Magic doesn't answer. By hand: `dev-magic-deploy status` or `rollback`. Players' reports: `dev-magic-reports`.
- **Tools:** the usual ones are installed. One that's missing: `nix run nixpkgs#NAME -- ARGS`, for Python `uv run --with NAME script.py`. Needed again and again: say so.
- **Servers you start** need a port from 3900 to 5999. With `--host`, Ryan can open it at `http://100.101.139.22:<port>`.
- **CPU and memory** are capped, and lower during a game or when it's hot. A build that's suddenly slow isn't a fault.
- **GitHub:** `gh` has no account here, git pushes with a key per repo. CI: `curl https://api.github.com/repos/statikana/<repo>/actions/runs`.
