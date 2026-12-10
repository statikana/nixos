{ ... }:
{
    services = {
        flatpak.enable = true;

        printing.enable = false; # CUPS

        openssh.enable = true;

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
