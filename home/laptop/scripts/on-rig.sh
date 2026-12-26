#!/usr/bin/env bash
# Runs a command from the project you're in on the rig, which is faster and lets the laptop be.
#   on-rig cargo test --workspace
#   on-rig --get out/result.txt ./compare.sh     ...and brings that file back
# The files go to ~/build/<repo> there: what changed, without what .gitignore names. A `.on-rig` file
# in the repo says more: `with ../other-repo` takes that along, `keep out/` sends it though ignored.
# It gives way to everything else on the rig, and only one runs at a time.
set -euo pipefail
rig=ryan@rig
get=()
while [[ "${1:-}" == --get ]]; do get+=("$2"); shift 2; done
[[ $# -gt 0 ]] || { echo "on-rig [--get file] command...: runs it in this project, on the rig" >&2; exit 2; }

here=$(git rev-parse --show-toplevel)
name() { basename "$(git -C "$1" remote get-url origin 2>/dev/null || echo "$1")" .git; }
inside=$(realpath --relative-to="$here" "$PWD")

# One after another, from before the files go: two checkouts of a repo share its folder there.
exec 9> "${XDG_RUNTIME_DIR:-/tmp}/on-rig.lock"
flock -n 9 || { echo "on-rig: waiting for the run before this one" >&2; flock 9; }

# By content, and without dates: another checkout of the same thing doesn't mean building it all again.
send() {
    local from=$1 rules=(--exclude=.git)
    if [[ -e "$from/.on-rig" ]]; then
        while read -r what path; do
            [[ "$what" == keep ]] && rules+=("--include=/$path" "--include=/$path**")
        done < "$from/.on-rig"
    fi
    rsync -rlpc --delete "${rules[@]}" --filter=':- .gitignore' "$from/" "$rig:build/$(name "$from")/"
}
ssh -o ConnectTimeout=8 "$rig" 'mkdir -p ~/build' || { echo "on-rig: can't reach the rig" >&2; exit 1; }
send "$here"
if [[ -e "$here/.on-rig" ]]; then
    while read -r what path; do
        [[ "$what" == with ]] && send "$(realpath "$here/$path")"
    done < "$here/.on-rig"
fi

there="build/$(name "$here")"
tools="nixpkgs#rustup nixpkgs#gcc nixpkgs#lld nixpkgs#nodejs_24 nixpkgs#python3 nixpkgs#gnumake"
code=0
# shellcheck disable=SC2029
ssh "$rig" "cd ~/$there/$inside && export RUSTFLAGS=-Clinker-features=-lld CHROMIUM=\$HOME/build/chromium/bin/chromium && exec nice -n 15 ionice -c 3 nix shell $tools --command bash -c $(printf '%q' "$(printf '%q ' "$@")")" || code=$?
for f in "${get[@]}"; do rsync -a "$rig:$there/$inside/$f" "$PWD/$f"; done
exit $code
