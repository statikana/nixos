# Ryan's own projects

This is about `~/nixos`, everything in `~/statikana`, and Cosmo's `Homelab` folder. Elsewhere, like school or paid work, that project's own rules hold and these don't.

What Ryan wants most, how they like things done and what they turned down: `Homelab/preferences.md` (`cosmo cat Homelab/preferences.md`; as `dev` on the rig, `~/Homelab/preferences.md`). Read it before proposing work, and change it when they pick or turn down something.

## Docs

Prose goes stale. Write as little as possible, and put each fact where it can't:

| What | Where |
|---|---|
| How a part works, and why it's like that | The top of its file, or a comment next to the line |
| What exists: services, ports, users, versions, what's live | Nowhere. `rig-map` on the rig and peckhamr.com/status/map/ read it from the running system |
| How to do something | A script with `--help`, with one line in the `README.md` |
| What to do when it fails | The error message or the alert says it |
| A rule | A test or a check that fails. Only if that can't be: the project's `CLAUDE.md` |
| Where to start reading | One line in the `README.md` |
| Plans, open to-dos, decisions, anything about the home network | Cosmo's `Homelab`, in the files that are there |

- Before writing a sentence in a doc, ask whether a command, a test or a comment can say it.
- A change that makes a sentence untrue changes or deletes that sentence, in the same commit.
- What's done is deleted: no logs, no "since" stories, no finished plans. Git and Cosmo's versions remember. (Magic's fixed bugs do stay in `magic-bugs.md`.)
- Before pushing, run `docs-check` in the repo: it finds what docs and comments name and isn't there any more.
- Save a memory only for what fits in none of these places.
