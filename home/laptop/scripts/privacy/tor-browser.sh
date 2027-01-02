# Tor Browser through this laptop's own Tor, which the bar's locks hold. By itself it would start a Tor
# of its own: one they don't hold, and Tor inside Tor while everything goes through Tor already.
# ($TOR_BROWSER is the package, set in packages.nix.)
route="$HOME/nixos/home/laptop/scripts/privacy/route.sh"

if ! why=$(bash "$route" tor-daemon start 2>&1); then
    notify-send -u critical "Tor Browser" "No Tor to go through: $why"
    exit 1
fi

# `none`: only use the proxy. It can't ask Tor for the circuit to show it then. A new one still works:
# that's only another name it signs in with.
TOR_PROVIDER=none TOR_SOCKS_HOST=127.0.0.1 TOR_SOCKS_PORT=9150 "$TOR_BROWSER/bin/tor-browser" "$@" || true

bash "$route" tor-daemon stop
