# What both ends of the vault's Syncthing agree on: modules/rig/vault (hub) and home/laptop/vault.nix.
# Device IDs are public; they come from each machine's own key (`syncthing device-id`).
{
    ids = {
        rig = "VQQQKW5-D2KKQXP-DFFGZJW-7SX5XVA-TZET4US-3VQ43TF-WP3ZOZW-5FQILQY";
        laptop = "M6A5OIA-XHFXJJM-3NTMPTQ-CJPVGKE-F4VCOG6-GU7CY6B-G74J6AS-SN64IQS";
    };
    settings = {
        options = {
            # Only the two machines, only over Tailscale.
            globalAnnounceEnabled = false;
            localAnnounceEnabled = false;
            relaysEnabled = false;
            natEnabled = false;
            urAccepted = -1;
            crashReportingEnabled = false;
        };
        folders.vault = {
            id = "vault";
            label = "Obsidian vault";
            ignorePerms = true;
            fsWatcherEnabled = true;
            fsWatcherDelayS = 2;
            maxConflicts = -1; # keep both versions of a clash, always
            ignorePatterns = [
                "/.git"
                "/.trash"
                "(?d).DS_Store"
                # Each device has its own open tabs, plugin list and Remotely Save settings.
                "/.obsidian/workspace*.json"
                "/.obsidian/community-plugins.json"
                "/.obsidian/plugins/remotely-save"
            ];
        };
    };
}
