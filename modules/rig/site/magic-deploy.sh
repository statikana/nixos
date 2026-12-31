# magic-deploy WEB-COMMIT ENGINE-COMMIT | rollback | status
# Puts these two commits of magic-web and magic-engine live (magic.nix). `dev` may run it too
# (../dev/dev.nix), so nothing of theirs runs as root here: the sources are read as `dev`, built in
# Nix's sandbox, and the server runs as `magic`. The tests are magic-web's deploy.sh's job.
profile=/nix/var/nix/profiles/magic
data=/var/lib/magic
health=http://127.0.0.1:8787/healthz # the one address that answers without the site's secret
say() { echo "magic-deploy: $*"; }
cd / # what runs as dev or magic below must be able to come back to where it started

exec 9> /run/magic-deploy.lock
flock -n 9 || { say "another one is running" >&2; exit 1; }

healthy() {
    # New card data is made first when the engine is new, and that takes a while.
    for _ in $(seq 150); do
        # Without card data it can't start, so there's nothing to wait for.
        if systemctl is-failed --quiet magic-cards; then say "making the card data failed" >&2; return 1; fi
        if systemctl is-active --quiet magic && curl -fsS -m 3 -o /dev/null "$health" 2>/dev/null; then return 0; fi
        sleep 2
    done
    return 1
}
restart() { systemctl restart magic; }
back() {
    [[ "$(readlink -f "$1")" == "$(readlink -f "$profile")" ]] || nix-env -p "$profile" --set "$1"
    restart && healthy
}

case "${1:-}" in
status)
    say "live: $(cat "$profile/revs" 2>/dev/null || echo "what the system was built with")"
    exit 0
    ;;
rollback)
    [[ $# -eq 1 ]] || exit 2
    nix-env -p "$profile" --rollback
    restart
    healthy || { say "it doesn't answer: journalctl -u magic" >&2; exit 1; }
    say "back to $(cat "$profile/revs")"
    exit 0
    ;;
esac
[[ $# -eq 2 && "$1" =~ ^[0-9a-f]{40}$ && "$2" =~ ^[0-9a-f]{40}$ ]] || { say "WEB-COMMIT ENGINE-COMMIT (all 40 characters), rollback or status" >&2; exit 2; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
chmod 755 "$tmp"
as_dev() { runuser -u dev -- env HOME=/home/dev PATH="$PATH" "$@"; }
take() { # REPO BRANCH COMMIT
    local repo=/home/dev/statikana/$1
    as_dev git -C "$repo" fetch --quiet origin "$2"
    as_dev git -C "$repo" merge-base --is-ancestor "$3" "origin/$2" || { say "$1: $3 isn't pushed to $2" >&2; exit 1; }
    mkdir "$tmp/$1"
    chown nobody "$tmp/$1"
    as_dev git -C "$repo" archive "$3" | runuser -u nobody -- tar -x -C "$tmp/$1"
    # Nix follows links as root while it reads the sources.
    [[ -z "$(find "$tmp/$1" -type l -print -quit)" ]] || { say "$1 has symbolic links, which could point anywhere here" >&2; exit 1; }
}
take magic-web main "$1"
take magic-engine master "$2"
# Nix fetches a git address that npm's lock file names by itself, while it reads the file: as root
# here, from anywhere, a folder on this machine included. So the lock may only name npm's registry.
# (A git address in Cargo.lock is refused by nixpkgs, unless a hash for it is written in the build.)
runuser -u nobody -- jq -e '[.. | objects | select(has("resolved")) | .resolved] | all(type == "string" and startswith("https://registry.npmjs.org/"))' "$tmp/magic-web/web/package-lock.json" > /dev/null \
    || { say "magic-web: web/package-lock.json names something that isn't on registry.npmjs.org" >&2; exit 1; }

say "building"
new=$(nix-build --no-out-link "$MAGIC_BUILD" --arg web "$tmp/magic-web" --arg engine "$tmp/magic-engine" --argstr engineRev "${2:0:7}" --argstr revs "web ${1:0:7}, engine ${2:0:7}")
old=$(readlink -f "$profile")
if [[ "$new" == "$old" ]]; then say "that's live already"; exit 0; fi

# As magic: the folder is Magic's own, and root doesn't write or delete where that says.
as_magic() { runuser -u magic -- "$@"; }
as_magic mkdir -p "$data/before-deploy"
as_magic sqlite3 "$data/magic.sqlite" ".backup $data/before-deploy/$(date +%Y%m%d%H%M%S).sqlite"
as_magic find "$data/before-deploy" -name '*.sqlite' | sort | head -n -3 | as_magic xargs -r rm --

nix-env -p "$profile" --set "$new"
restart || true
if healthy; then
    nix-env -p "$profile" --delete-generations +5
    say "live: $(cat "$profile/revs")"
else
    say "it doesn't answer, so back to the one before" >&2
    journalctl --no-pager -n 30 -u magic -u magic-cards >&2
    back "$old" || say "and that one doesn't answer either" >&2
    exit 1
fi
