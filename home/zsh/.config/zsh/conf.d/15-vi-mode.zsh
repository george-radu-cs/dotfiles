# zsh's built-in vi mode. Loaded before the plugins and tools bind their keys,
# so their bindings land in the vi keymaps. Starship's ❮ shows the mode.

bindkey -v

# Esc switches to normal mode at once. zsh waits KEYTIMEOUT (in 1/100 s, default
# 40) for a longer key sequence; terminals send those within 10 ms.
KEYTIMEOUT=1

# Cursor shape per mode: bar while typing, block in normal and visual mode,
# underline in replace mode (R). Uses the DECSCUSR escape (WezTerm, tmux, Konsole…).
autoload -Uz add-zle-hook-widget

set_cursor_shape_for_mode() {
  local shape
  if [[ $KEYMAP == vicmd ]]; then
    shape=2                              # steady block
  elif [[ $ZLE_STATE == *overwrite* ]]; then
    shape=4                              # steady underline
  else
    shape=6                              # steady bar
  fi
  print -n "\e[$shape q"
}
# Programs started from the prompt get the terminal's own cursor back.
reset_cursor_shape() { print -n '\e[0 q' }

add-zle-hook-widget keymap-select set_cursor_shape_for_mode
add-zle-hook-widget line-init set_cursor_shape_for_mode
add-zle-hook-widget line-finish reset_cursor_shape

# vv: edit the whole command in $EDITOR (nvim); :wq brings it back to the
# prompt, :cq discards the edit. The first v starts visual mode, the second one
# (in visual mode) opens nvim. edit-command-line would send only the selection,
# so the selection is cleared first.
autoload -Uz edit-command-line
zle -N edit-command-line
edit_whole_command_in_editor() {
  REGION_ACTIVE=0
  zle edit-command-line
}
zle -N edit_whole_command_in_editor
bindkey -M visual v edit_whole_command_in_editor
