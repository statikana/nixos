#!/usr/bin/env bash
# Laptop to phone, bound to keys (hyprland/binds.lua): cosmo-send.sh <clipboard|screenshot>
# The text lands on Cosmo's shared clipboard, a screenshot in its "From Laptop" folder.
set -uo pipefail
say() { notify-send Cosmo "$1" >/dev/null 2>&1 || true; }

case "${1:-clipboard}" in
    clipboard)
        if out=$(cosmo clip send 2>&1); then say "Clipboard: $out"; else say "Not sent. ${out#cosmo: }"; fi
        ;;
    screenshot)
        dir=$(mktemp -d)
        trap 'rm -rf "$dir"' EXIT
        file="$dir/Screenshot $(date '+%Y-%m-%d %H.%M.%S').png"
        area=$(slurp 2>/dev/null) || exit 0
        grim -g "$area" "$file" || { say "Couldn't take the screenshot"; exit 1; }
        if out=$(cosmo put "$file" "From Laptop/" 2>&1); then say "Screenshot sent"; else say "Not sent. ${out#cosmo: }"; fi
        ;;
    *)
        echo "usage: $0 <clipboard|screenshot>" >&2
        exit 2
        ;;
esac
