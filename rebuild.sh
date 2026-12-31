#!/usr/bin/env bash
set -euo pipefail

EXEC_DIR=$(pwd)
CFG_DIR="/home/ryan/nixos"

# One at a time, for both machines: a second switch fails while the first is still at it. flock holds
# the lock itself (-o), so nothing left running in the background can keep it. What's edited here
# during a rebuild still ends up in that rebuild's commit.
LOCK="${CFG_DIR}/.git/rebuild.lock"
if [[ -z "${REBUILD_LOCKED:-}" ]]; then
    flock -n "$LOCK" true || echo "(another rebuild is running, waiting for it to finish)"
    exec env REBUILD_LOCKED=1 flock -o "$LOCK" bash "${CFG_DIR}/rebuild.sh" "$@"
fi

NOW=$(date +'%Y-%m-%d %T')

# `rebuild.sh rig [offline]` builds the rig's config here and deploys it over SSH.
# Anything else rebuilds this machine.
HOST=$(hostname)
REMOTE=""
if [[ "${1:-}" == "rig" ]]; then
    HOST=rig
    REMOTE=1
    shift
fi

cd "$CFG_DIR"
echo "(moved into ${CFG_DIR})"
echo "dont forget you can use reb-offline or \"rebuild.sh offline\" if you dont have internet to skip git push"

# Register any untracked files so Nix flakes include them, but only commit/push AFTER rebuild succeeds
find "$CFG_DIR" -name '*.nix' -exec nixfmt --indent=4 {} +
git add -N .
# No password prompts, so non-interactive tools (Claude Code) can deploy too:
#   rig:    builds on the rig (it keeps its own Ollama build; faster CPU) and deploys as root over Tailscale SSH (the tailnet policy allows root).
#   laptop: builds as ryan (nh: nom output + nvd diff), then switches with
#           nixos-deploy-system, which sudo allows without a password
#           (modules/common/core/deploy.nix). Before that command exists (the first deploy
#           after it was added), the switch asks for the sudo password once.
DEPLOY=/run/current-system/sw/bin/nixos-deploy-system
LINK="${XDG_RUNTIME_DIR:-/tmp}/nixos-system-${HOST}"
if [[ -n "$REMOTE" ]]; then
    nixos-rebuild switch --flake "${CFG_DIR}#${HOST}" --build-host "root@${HOST}" --target-host "root@${HOST}"
elif command -v nh >/dev/null; then
    nh os build "$CFG_DIR" --hostname "$HOST" --out-link "$LINK"
    SYS=$(readlink -f "$LINK")
    if [[ -x "$DEPLOY" ]]; then
        sudo "$DEPLOY" "$SYS"
    else
        sudo nix-env -p /nix/var/nix/profiles/system --set "$SYS"
        sudo "$SYS/bin/switch-to-configuration" switch
    fi
else
    # first switch on a fresh install, before nh exists
    sudo nixos-rebuild switch --flake "${CFG_DIR}#${HOST}"
fi

git add .
if ! git diff --cached --quiet; then
    git commit -m "nixos-rebuild ${HOST} [$NOW]"
    if [[ "${1:-}" != "offline" ]]; then
        git push
    fi
else
    echo "(no config changes to commit)"
fi

# The last thing, so it's read. A wrong doc doesn't hold a rebuild back.
if command -v docs-check >/dev/null; then docs-check "$CFG_DIR" || true; fi

cd "$EXEC_DIR"
echo "(moved back to ${EXEC_DIR})"
