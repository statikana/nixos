# The DSCP value that says "on through Mullvad, or not at all". The laptop puts it on what it sends
# through the rig while it's locked to Mullvad (modules/laptop/networking/egress-lock). The rig rejects
# what carries it and would leave any other way, and takes it off (modules/rig/settings/vpn.nix).
# 11 is one of the values that are free for local use.
11
