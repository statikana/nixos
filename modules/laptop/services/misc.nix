{ ... }:
{
    services = {
        flatpak.enable = true;

        printing.enable = false; # CUPS

        # Keys only. Port 22 is open on every network this laptop joins, and the rig's programs can
        # reach it over the tailnet.
        openssh = {
            enable = true;
            settings = {
                PasswordAuthentication = false;
                KbdInteractiveAuthentication = false;
            };
        };

        # mDNS (.local) resolution + publishing
        avahi = {
            enable = true;
            nssmdns4 = true;
            openFirewall = true;
            settings.publish = {
                disable-publishing = false;
                disable-user-service-publishing = false;
                publish-addresses = true;
            };
        };
    };
}
