# Tool integrations. `tool init zsh` output is cached and only regenerated when
# the tool's binary changes (newer, or now found at a different path, e.g. after
# moving from Homebrew to mise); that saves a subprocess per tool on every start.

_source_cached_init() {
  local tool_name=$1
  shift
  if (( ! $+commands[$tool_name] )); then
    return 1
  fi

  local init_file=$XDG_CACHE_HOME/zsh/eval-$tool_name.zsh
  local tool_binary=$commands[$tool_name]
  if [[ ! -s $init_file || $tool_binary -nt $init_file || ! -r $init_file.src || $(<$init_file.src) != $tool_binary ]]; then
    if ! "$@" >|"$init_file" 2>/dev/null; then
      rm -f "$init_file" "$init_file.src"
      return 1
    fi
    print -r -- "$tool_binary" >|"$init_file.src"
  fi
  source "$init_file"
}

# Theme (written by `theme <name>`): BAT_THEME, fzf colours, …
_theme_environment="$XDG_STATE_HOME/dotfiles/theme/shell.zsh"
if [[ -r $_theme_environment ]]; then
  source "$_theme_environment"
else
  export BAT_THEME=gruvbox-dark
fi
unset _theme_environment

# mise: java, node, bun, go, python, … (and the Linux CLI tools)
_source_cached_init mise mise activate zsh

# fzf
export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
export FZF_CTRL_T_COMMAND=$FZF_DEFAULT_COMMAND
export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
export FZF_DEFAULT_OPTS="--height=40% --layout=reverse --border=rounded --info=inline-right ${DOTFILES_FZF_COLORS:-}"
export FZF_CTRL_T_OPTS="--preview 'bat --color=always --style=numbers --line-range=:300 {} 2>/dev/null'"
export FZF_ALT_C_OPTS="--preview 'eza --tree --level=2 --color=always --icons=auto {} 2>/dev/null'"
_source_cached_init fzf fzf --zsh

# Ctrl-R: fill every line from the prompt to the bottom of the terminal. Near
# the bottom (less than 40% of the screen free) it falls back to fzf's default:
# 40% of the screen, scrolling up to make room.
fzf_history_below_cursor() {
  local escape cursor_row cursor_column height
  print -n '\e[6n' >/dev/tty                     # terminal replies "\e[row;columnR"
  IFS='[;' read -rs -d R -t 1 escape cursor_row cursor_column </dev/tty
  if [[ $cursor_row == <-> ]] && (( LINES - cursor_row >= LINES * 40 / 100 )); then
    height=$(( LINES - cursor_row ))   # room below: use all of it
  else
    height=40%                         # near the bottom: fzf's default
  fi

  local FZF_CTRL_R_OPTS="--height=$height ${FZF_CTRL_R_OPTS-}"
  zle fzf-history-widget
}
if (( $+widgets[fzf-history-widget] )); then
  zle -N fzf_history_below_cursor
  bindkey -M emacs '^R' fzf_history_below_cursor
  bindkey -M viins '^R' fzf_history_below_cursor
  bindkey -M vicmd '^R' fzf_history_below_cursor
fi

# fzf --zsh binds Tab to its own completion; give Tab back to fzf-tab.
if (( $+functions[enable-fzf-tab] )); then
  enable-fzf-tab
fi

# zoxide: `z foo`, `zi` for interactive
_source_cached_init zoxide zoxide init zsh

# prompt
export STARSHIP_CACHE="$XDG_CACHE_HOME/starship"
_source_cached_init starship starship init zsh
