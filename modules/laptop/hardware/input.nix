# Input devices and USB device permissions.
{ pkgs, ... }:
{
    services.libinput.enable = true; # touchpad

    services.udev = {
        extraRules = ''
            SUBSYSTEM=="hidraw", ATTRS{idVendor}=="1915", ATTRS{idProduct}=="520a", MODE="0660", GROUP="input"
            # Prevent the Logitech Bolt USB receiver from repeatedly waking the laptop out of s2idle while the lid is closed
            ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="046d", ATTR{idProduct}=="c548", ATTR{power/wakeup}="disabled"
        '';

        # NumWorks calculator; must run before 73-seat-late.rules so TAG+="uaccess" takes effect
        packages = [
            (pkgs.writeTextDir "etc/udev/rules.d/50-numworks-calculator.rules" ''
                SUBSYSTEM=="usb", ATTR{idVendor}=="0483", ATTR{idProduct}=="a291", TAG+="uaccess"
                SUBSYSTEM=="usb", ATTR{idVendor}=="0483", ATTR{idProduct}=="df11", TAG+="uaccess"
                SUBSYSTEM=="usb", ATTR{idVendor}=="0483", ATTR{idProduct}=="a51a", TAG+="uaccess"
            '')
        ];
    };
}
