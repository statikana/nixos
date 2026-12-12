# Kitty terminal. Ported from the old ~/.wezterm.lua: Catppuccin Mocha, 10pt,
# 145x34 initial size, bottom tab bar hidden until a second tab opens.
{ ... }:
{
    programs.kitty = {
        enable = true;
        themeFile = "Catppuccin-Mocha";
        font = {
            name = "JetBrainsMono Nerd Font";
            size = 10;
        };
        shellIntegration.enableFishIntegration = true;

        settings = {
            shell = "fish";
            confirm_os_window_close = 0;
            enable_audio_bell = false;

            remember_window_size = false;
            initial_window_width = "145c";
            initial_window_height = "34c";

            # Tab bar
            tab_bar_edge = "bottom";
            tab_bar_style = "separator";
            tab_separator = "\"\"";
            tab_bar_min_tabs = 2;
            tab_title_max_length = 32;
            tab_title_template = "\" {index}: {title} \"";
            active_tab_font_style = "bold";
            inactive_tab_font_style = "normal";
            tab_bar_background = "#11111b"; # crust
            active_tab_background = "#cba6f7"; # mauve
            active_tab_foreground = "#11111b";
            inactive_tab_background = "#1e1e2e"; # base
            inactive_tab_foreground = "#a6adc8"; # subtext0
        };
    };

    home.sessionVariables.TERMINAL = "kitty";
}
