# Editor-style command-line editing on top of fish's default (emacs) bindings.
# Installed to ~/.config/fish/conf.d by home/shell.nix.
#
#   shift-left/right          select by character
#   ctrl-shift-left/right     select by word
#   shift-home/end            select to start/end of line
#   ctrl-a                    select all
#   typing / backspace / del  replace or delete the selection
#   ctrl-c                    copy selection (no selection: clear the line, as before)
#   ctrl-x                    cut selection  (no selection: copy the whole line)
#   ctrl-v                    paste, replacing the selection
#   ctrl-z / ctrl-shift-z     undo / redo (fish defaults)
#   plain arrows/home/end     move and drop the selection (enter drops it too)
#
# Clicking in the prompt to move the cursor is handled by kitty + fish
# shell integration; kitty's own ctrl+shift+arrow shortcuts are unmapped in
# home/laptop/desktop/kitty.nix so they reach fish.

function __ek_has_selection
    commandline --selection-start >/dev/null
end

function __ek_select --description 'Extend the selection with a readline motion'
    __ek_has_selection; or commandline -f begin-selection
    commandline -f $argv
end

function __ek_select_all
    commandline -f end-selection beginning-of-buffer begin-selection end-of-buffer
end

function __ek_delete_selection --description 'Delete the selected text, if any'
    set -l start (commandline --selection-start); or return 0
    set -l stop (commandline --selection-end)
    # selection-end is exclusive; string sub is 1-based
    set -l buf (commandline --current-buffer | string collect)
    set -l before (string sub --length $start -- $buf | string collect)
    set -l after (string sub --start (math $stop + 1) -- $buf | string collect)
    commandline --replace -- "$before$after"
    commandline --cursor $start
    commandline -f end-selection
end

function __ek_backspace
    if __ek_has_selection
        __ek_delete_selection
    else
        commandline -f backward-delete-char
    end
end

function __ek_delete
    if __ek_has_selection
        __ek_delete_selection
    else
        commandline -f delete-char
    end
end

function __ek_copy
    if __ek_has_selection
        fish_clipboard_copy
        commandline -f end-selection
    else
        commandline -f end-selection clear-commandline
    end
end

function __ek_cut
    fish_clipboard_copy
    __ek_delete_selection
end

function __ek_paste
    __ek_delete_selection
    fish_clipboard_paste
end

function __ek_bind_keys
    bind '' __ek_delete_selection self-insert

    bind shift-left '__ek_select backward-char'
    bind shift-right '__ek_select forward-single-char'
    bind ctrl-shift-left '__ek_select backward-word'
    bind ctrl-shift-right '__ek_select forward-word'
    bind shift-home '__ek_select beginning-of-line'
    bind shift-end '__ek_select end-of-line'
    bind ctrl-a __ek_select_all

    bind left end-selection backward-char
    bind right end-selection forward-char
    bind ctrl-left end-selection backward-token
    bind ctrl-right end-selection forward-token
    bind home end-selection beginning-of-line
    bind end end-selection end-of-line

    bind enter end-selection execute

    bind backspace __ek_backspace
    bind delete __ek_delete
    bind ctrl-c __ek_copy
    bind ctrl-x __ek_cut
    bind ctrl-v __ek_paste
end

function fish_user_key_bindings
    __ek_bind_keys
end
