{ ... }:
{
    services.mako = {
        enable = true;
        settings = {
            font = "JetBrainsMono Nerd Font 10";
            anchor = "top-right";
            layer = "overlay";
            width = 340;
            height = 140;
            margin = "12,12,0,0";
            padding = "10,12";
            border-size = 1;
            border-radius = 4;
            default-timeout = 5000;
            max-visible = 4;
            max-history = 20;
            icons = true;
            max-icon-size = 36;
            markup = true;
            actions = true;
            sort = "-time";

            # Monokai Pro Dark palette
            background-color = "#221f22ee";
            text-color = "#fcfcfa";
            border-color = "#3a373b";
            progress-color = "over #ffd86633";

            "urgency=low" = {
                border-color = "#524e53";
                text-color = "#939293";
                default-timeout = 3000;
            };

            "urgency=normal" = {
                border-color = "#ffd86699";
            };

            "urgency=high" = {
                border-color = "#ff6188";
                text-color = "#fcfcfa";
                default-timeout = 0;
            };

            "mode=do-not-disturb" = {
                invisible = 1;
            };
        };
    };
}
