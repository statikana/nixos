# Commit what changed in the vault and push it. Run by vault-git.service as the user `vault`, with
# GIT_DIR, GIT_WORK_TREE and GIT_SSH_COMMAND set. A failure shows up as a phone alert.
set -euo pipefail
cd "$VAULT"
remote=git@github.com:statikana/obsidian.git
most_deleted=60

if [ ! -d "$GIT_DIR" ]; then
    git init -q -b main
    git config core.fileMode false # the synced copy has its own permissions
    git config user.name "Vault (rig)"
    git config user.email "vault@rig"
    git remote add origin "$remote"
    git fetch -q origin main
    git reset -q origin/main # history from GitHub, files as they are here
fi

# Syncthing's own files, and one that differs per device.
printf '%s\n' /.stfolder /.stignore /.stversions /.obsidian/community-plugins.json > "$GIT_DIR/info/exclude"
git rm -rq --cached --ignore-unmatch .stfolder .stignore

git add -A
deleted=$(git diff --cached --name-only --diff-filter=D | wc -l)
if [ "$deleted" -gt "$most_deleted" ] && [ ! -e "$HOME/allow-mass-delete" ]; then
    git reset -q
    echo "$deleted files are gone from the vault. Not saving that. If it's right: touch $HOME/allow-mass-delete" >&2
    exit 1
fi
rm -f "$HOME/allow-mass-delete"
if ! git diff --cached --quiet; then
    git commit -qm "vault: $(date '+%Y-%m-%d %H:%M') ($(git diff --cached --name-only | wc -l) files)"
fi

git fetch -q origin main
if [ "$(git rev-list --count HEAD..origin/main)" -gt 0 ]; then
    # Someone pushed from elsewhere. Both sides of a conflict stay in git; a person has to look.
    git rebase -q --autostash origin/main || { git rebase --abort; echo "GitHub has changes that clash with the vault" >&2; exit 1; }
fi
if [ "$(git rev-list --count origin/main..HEAD)" -gt 0 ]; then
    git push -q origin HEAD:main
    echo "saved $(git rev-parse --short HEAD)"
fi
