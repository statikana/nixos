# Wired first, Wi-Fi as a fallback, both through NetworkManager. NetworkManager prefers
# Ethernet when both are up (lower route metric), so Wi-Fi only carries traffic when
# the cable is out. Admin access: SSH on the home network, Tailscale from anywhere.
{ config, ... }:
{
    networking = {
        networkmanager = {
            enable = true;
            # Wired needs nothing: NetworkManager brings up any cable with DHCP.
            # The home Wi-Fi profile comes from secrets/rig.yaml (home-wifi), as
            #   HOME_WIFI_SSID=...
            #   HOME_WIFI_PSK=...
            ensureProfiles = {
                environmentFiles = [ config.sops.secrets.home-wifi.path ];
                profiles.home-wifi = {
                    connection = {
                        id = "home-wifi";
                        type = "wifi";
                        autoconnect = true;
                    };
                    wifi = {
                        mode = "infrastructure";
                        ssid = "$HOME_WIFI_SSID";
                    };
                    # wpa-psk covers WPA2 and WPA2/WPA3 mixed. A WPA3-only network needs "sae".
                    wifi-security = {
                        key-mgmt = "wpa-psk";
                        psk = "$HOME_WIFI_PSK";
                    };
                    ipv4.method = "auto";
                    ipv6.method = "auto";
                };
            };
        };

        firewall = {
            enable = true;
            # Admin services are reachable over Tailscale. Open at home: SSH (key-only), Tailscale's
            # UDP port, and what a module opens itself (`rig-map` lists it).
            trustedInterfaces = [ "tailscale0" ];
            allowedTCPPorts = [ 22 ];
            checkReversePath = "loose"; # needed by Tailscale
        };
    };

    # One-time login after the first boot: `sudo tailscale up --ssh` (see hosts/rig/INSTALL.md).
    services.tailscale = {
        enable = true;
        openFirewall = true; # UDP 41641, for direct (not relayed) links
        # An exit node: on someone else's Wi-Fi, a phone or laptop can send everything through home.
        # The home network itself stays out of reach that way. Allowed once in the admin console.
        useRoutingFeatures = "server";
        extraSetFlags = [ "--advertise-exit-node" ];
    };

    services.openssh = {
        enable = true;
        openFirewall = false; # port 22 is opened above; Cosmo's SFTP port (cosmo.nix) is tailnet only
        settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
            PermitRootLogin = "no";
        };
        # Only the pre-generated ed25519 key (hosts/rig/ssh_host_ed25519_key.pub). sops-nix
        # decrypts this machine's secrets with it, so it must survive reinstalls.
        hostKeys = [
            {
                path = "/etc/ssh/ssh_host_ed25519_key";
                type = "ed25519";
            }
        ];
    };
}
