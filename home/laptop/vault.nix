# The laptop's copy of the Obsidian vault, ~/obsidian/umich, kept the same as the rig's /srv/vault by
# Syncthing over Tailscale. Everything else that happens to the vault (GitHub, iPhone, website, chat)
# happens on the rig: modules/rig/vault.
{ config, lib, ... }:
let
    peers = import ../../lib/vault-sync.nix;
in
{
    services.syncthing = {
        enable = true;
        guiAddress = "127.0.0.1:8384";
        overrideDevices = true;
        overrideFolders = true;
        settings = lib.recursiveUpdate peers.settings {
            options.listenAddresses = [ "tcp://127.0.0.1:22000" ]; # we call the rig, nobody calls us
            devices.rig = {
                id = peers.ids.rig;
                addresses = [ "tcp://100.101.139.22:22000" ];
            };
            folders.vault = {
                path = "${config.home.homeDirectory}/obsidian/umich";
                devices = [ "rig" ];
            };
        };
    };
}
