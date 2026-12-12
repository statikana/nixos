# Kitty terminal: Monokai Pro palette, 10pt JetBrainsMono, 145x34 initial
# size, bottom tab bar hidden until a second tab opens. Command-line editing
# keys (shift-select, ctrl-a, ctrl-c/x/v) live in fish: home/fish/editor-keys.fish.
{ ... }:
let
    # Monokai Pro (default filter). Not in nixpkgs' kitty-themes, so it's inlined.
    mp = {
        bg = "#2d2a2e";
        bgDark = "#221f22";
        bgLight = "#403e41";
        selection = "#5b595c";
        comment = "#727072";
        dim = "#939293";
        fg = "#fcfcfa";
        red = "#ff6188";
        orange = "#fc9867";
        yellow = "#ffd866";
        green = "#a9dc76";
        cyan = "#78dce8";
        purple = "#ab9df2";
    };
in
{
    programs.kitty = {
        enable = true;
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

            # Colors
            background = mp.bg;
            foreground = mp.fg;
            cursor = mp.fg;
            cursor_text_color = mp.bg;
            selection_background = mp.selection;
            selection_foreground = mp.fg;
            url_color = mp.cyan;
            color0 = mp.bgLight;
            color8 = mp.comment;
            color1 = mp.red;
            color9 = mp.red;
            color2 = mp.green;
            color10 = mp.green;
            color3 = mp.yellow;
            color11 = mp.yellow;
            color4 = mp.orange;
            color12 = mp.orange;
            color5 = mp.purple;
            color13 = mp.purple;
            color6 = mp.cyan;
            color14 = mp.cyan;
            color7 = mp.fg;
            color15 = mp.fg;

            # Tab bar
            tab_bar_edge = "bottom";
            tab_bar_style = "separator";
            tab_separator = "\"\"";
            tab_bar_min_tabs = 2;
            tab_title_max_length = 32;
            tab_title_template = "\" {index}: {title} \"";
            active_tab_font_style = "bold";
            inactive_tab_font_style = "normal";
            tab_bar_background = mp.bgDark;
            active_tab_background = mp.yellow;
            active_tab_foreground = mp.bg;
            inactive_tab_background = mp.bgLight;
            inactive_tab_foreground = mp.dim;
        };

        keybindings = {
            # Pass these through to fish for word selection / redo instead of
            # kitty's tab switching and jump-to-prompt (tabs: ctrl+tab, ctrl+shift+tab).
            "ctrl+shift+left" = "no_op";
            "ctrl+shift+right" = "no_op";
            "ctrl+shift+z" = "no_op";
            # With a mouse selection, ctrl+c copies it; otherwise it's a normal ctrl+c.
            "ctrl+c" = "copy_and_clear_or_interrupt";
        };
    };

    home.sessionVariables.TERMINAL = "kitty";
}
