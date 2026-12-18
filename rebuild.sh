#!/usr/bin/env bash
set -euo pipefail

EXEC_DIR=$(pwd)
CFG_DIR="/home/ryan/nixos"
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
# nh: nom build output + nvd diff of what changed; asks for sudo itself.
# Falls back to plain nixos-rebuild when nh isn't installed yet (first switch, fresh install).
if [[ -n "$REMOTE" ]]; then
    # builds on the laptop, copies to the rig, asks for ryan's sudo password on the rig
    nixos-rebuild switch --flake "${CFG_DIR}#${HOST}" --target-host "ryan@${HOST}" --sudo --ask-sudo-password
elif command -v nh >/dev/null; then
    nh os switch "$CFG_DIR" --hostname "$HOST"
else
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

cd "$EXEC_DIR"
echo "(moved back to ${EXEC_DIR})"
