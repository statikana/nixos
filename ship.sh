#!/usr/bin/env bash
# Puts a repo that this flake pins live on the rig: gets the newest version, tests it, pushes it,
# updates the pin and rebuilds. Commit there first.
#   ship              what's pinned, and what waits to be shipped
#   ship NAME         rig-runner, courses or da-check
#   ship magic        magic-web and magic-engine together, with their own deploy.sh (robots included).
#                     They aren't pinned: `magic-deploy` on the rig puts them live (modules/rig/site/magic.nix)
# The site isn't pinned here: pushing it is enough. This repo's own changes: reb and reb-rig.
set -euo pipefail

CFG_DIR="$HOME/nixos"
CODE_DIR="$HOME/statikana"
PINNED=(rig-runner courses da-check)

say() { printf '\n== %s\n' "$*"; }
die() { echo "ship: $*" >&2; exit 1; }
pin() { jq -r --arg r "$1" '.nodes[.nodes.root.inputs[$r]].locked.rev' "$CFG_DIR/flake.lock"; }

# The newest version of a repo, with nothing in it that isn't committed.
fresh() {
    local dir="$CODE_DIR/$1" branch main
    [[ -d "$dir" ]] || die "no $dir"
    [[ -z "$(git -C "$dir" status --porcelain --untracked-files=no)" ]] || die "$1 has changes that aren't committed"
    branch=$(git -C "$dir" branch --show-current)
    main=$(git -C "$dir" rev-parse --abbrev-ref origin/HEAD 2>/dev/null) || main=origin/$([[ "$1" == magic-engine ]] && echo master || echo main)
    [[ "origin/$branch" == "$main" ]] || die "$1 is on '$branch', and the rig runs ${main#origin/}"
    git -C "$dir" fetch --quiet origin
    git -C "$dir" merge --quiet --ff-only "$main" || die "$1 and GitHub have both moved on; merge them first"
    git -C "$dir" ls-files --others --exclude-standard | sed "s|^|(not in git, so not shipped: $1/|; s|\$|)|"
}

# A rebuild commits whatever has changed in ~/nixos, so nothing else may be waiting there. A changed
# flake.lock may: that's a ship that failed halfway, tried again.
config_clean() {
    local other
    other=$(git -C "$CFG_DIR" status --porcelain | grep -v ' flake\.lock$' || true)
    [[ -z "$other" ]] || die "~/nixos has changes of its own, which would go live too. Finish those first (reb-rig):
$other"
}

run_tests() {
    cd "$CODE_DIR/$1"
    case "$1" in
        rig-runner)
            # rustup's linker wrapper points at a Nix path that comes and goes
            RUSTFLAGS="${RUSTFLAGS:--Clinker-features=-lld}" cargo test --quiet
            python3 -m unittest discover -s vault
            ;;
        courses)
            npm ci --silent
            npm run --silent verify
            ;;
        da-check) python3 -m unittest ;;
    esac
}

units() {
    case "$1" in
        rig-runner) echo rig-runner.service vault-service.service ;;
        courses) echo courses.service ;;
        da-check) echo da-check.timer ;;
    esac
}

overview() {
    local r dir pinned head n state
    for r in "${PINNED[@]}"; do
        dir="$CODE_DIR/$r"
        pinned=$(pin "$r")
        git -C "$dir" fetch --quiet origin
        head=$(git -C "$dir" rev-parse '@{upstream}')
        n=$(git -C "$dir" rev-list --count "$pinned..$head")
        state="live"
        ((n == 0)) || state="$n pushed, not shipped"
        n=$(git -C "$dir" rev-list --count "$head..HEAD")
        ((n == 0)) || state+=", $n not pushed"
        [[ -z "$(git -C "$dir" status --porcelain --untracked-files=no)" ]] || state+=", changes not committed"
        printf '%-13s %s  %s\n' "$r" "${pinned:0:7}" "$state"
    done
    printf '%-13s %s\n' magic "$(ssh -o BatchMode=yes -o ConnectTimeout=5 root@rig magic-deploy status 2>/dev/null | sed 's/^magic-deploy: live: //' || true)"
}

name="${1:-}"
[[ $# -le 1 ]] || die "one at a time"
case "$name" in
    "") overview; exit ;;
    magic | magic-web | magic-engine)
        fresh magic-engine
        fresh magic-web
        exec "$CODE_DIR/magic-web/deploy.sh"
        ;;
    rig-runner | courses | da-check) ;;
    peckhamr.com | site) die "the site goes live by itself: push it, then 'npm run deploy' there to watch" ;;
    *) sed -n '2,/^set /{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 2 ;;
esac

config_clean
fresh "$name"
rev=$(git -C "$CODE_DIR/$name" rev-parse HEAD)
if [[ "$(pin "$name")" == "$rev" ]] && git -C "$CFG_DIR" diff --quiet HEAD -- flake.lock; then
    echo "$name ${rev:0:7} is live already"
    exit
fi

say "Tests"
(run_tests "$name")

if command -v docs-check >/dev/null; then
    docs-check "$CODE_DIR/$name" || die "its docs name things that aren't there. Fix those, commit, and ship again"
fi

say "Going live: $name ${rev:0:7}"
git -C "$CODE_DIR/$name" push --quiet
nix flake update "$name" --flake "$CFG_DIR"
[[ "$(pin "$name")" == "$rev" ]] || die "the pin is $(pin "$name"), not $rev: did somebody push just now? Run it again"
bash "$CFG_DIR/rebuild.sh" rig || die "the rebuild failed. Fix it and run this again, or go back with: git -C ~/nixos checkout flake.lock"

say "On the rig"
sleep 5 # long enough for a service that dies at the start
read -ra list <<<"$(units "$name")"
if ! ssh -o BatchMode=yes root@rig systemctl is-active "${list[@]}"; then
    die "not all of ${list[*]} run. See: ssh root@rig journalctl -e -u ${list[0]}
To go back: git revert the change there, and ship again"
fi
echo "$name ${rev:0:7} is live"
