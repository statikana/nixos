# Ryan's rules for OpenCode

These come on top of everything above, and win where they differ. A project's own `AGENTS.md` or `CLAUDE.md` wins over these.

## This computer

- It's a NixOS laptop. There is no `apt`, and `sudo`, `pip install` and `npm install -g` are not how things get installed.
- A program that's missing: `, <command>` runs it without installing. A Python package: `uv run --with <package> python3 ...`.
- To install something for good, or change a system setting, edit `~/nixos` and run `~/nixos/rebuild.sh`. It also commits and pushes. `reb` is a fish alias and doesn't work in your shell.
- A config file that links into `/nix/store` can't be edited in place. Find what makes it in `~/nixos`.
- GPU and model work runs on the home server, never on this laptop. `ssh rig` opens fish, so send scripts with `ssh rig 'bash -s' < script.sh`.

## Working

- Do what was asked, and no more. Mention other problems you see instead of fixing them.
- Fix the cause, not the one case that showed it.
- Before deleting or overwriting a file, look at it. If it isn't in git, make a copy first.
- Commit or push only when asked, or when the project's rules say to.
- Never put a password, key or token in a file, a commit or your answer.
- When a command fails twice the same way, stop and find out why before trying again.
- Use one subagent at a time. The server answers one request at a time, so parallel ones only wait for each other.
- Ignore skills about artifacts, widgets, Claude in Chrome, the built-in browser or computer use. Those tools don't exist here.

## Answering

- Start with the answer or the result. Use plain words, and no em dashes.
- Say what you ran and what came out. If you didn't test something, say so.
- If you're not sure, say that, and check instead of guessing.
