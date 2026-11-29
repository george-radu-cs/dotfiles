# shellcheck shell=bash
# Post-link setup: login shell, tmux plugins, neovim plugins, default theme.

setup_shell() {
  local zsh_path
  if ! zsh_path=$(command -v zsh); then
    [[ $DRY_RUN == 1 ]] || exit_with_error "zsh not installed"
    zsh_path=/bin/zsh   # dry run before the packages step installed it
  fi

  if [[ ${SHELL:-} != "$zsh_path" && $(basename "${SHELL:-}") != zsh ]]; then
    if ! grep -qx "$zsh_path" /etc/shells; then
      echo "$zsh_path" | write_root_file /etc/shells -a
    fi
    if [[ $EUID -eq 0 ]]; then
      print_warning "running as root — skipped chsh"
    else
      if run_as_root chsh -s "$zsh_path" "$USER"; then
        print_success "login shell → $zsh_path (takes effect on next login)"
      else
        print_warning "could not change the login shell — run: chsh -s $zsh_path"
      fi
    fi
  else
    print_success "login shell is zsh"
  fi

  # History moved from ~/.zsh_history to the XDG state dir; carry it over once.
  local hist="$XDG_STATE_HOME/zsh/history"
  if [[ -s $HOME/.zsh_history && ! -e $hist ]]; then
    run mkdir -p "$(dirname "$hist")"
    run cp "$HOME/.zsh_history" "$hist"
    print_success "copied ~/.zsh_history → $(path_with_tilde "$hist")"
  fi

  # antidote (zsh plugin manager); .zshrc also self-installs it if missing.
  local antidote="$XDG_DATA_HOME/antidote"
  [[ -d $antidote ]] || run git clone --depth=1 --quiet https://github.com/mattmc3/antidote.git "$antidote"
  print_success "antidote ready"
}

setup_tmux() {
  local tpm="$XDG_DATA_HOME/tmux/plugins/tpm"
  [[ -d $tpm ]] || run git clone --depth=1 --quiet https://github.com/tmux-plugins/tpm "$tpm"
  # tpm's installer needs the config path and a (temporary) server.
  if [[ $DRY_RUN != 1 ]] && command_exists tmux; then
    if TMUX_PLUGIN_MANAGER_PATH="$XDG_DATA_HOME/tmux/plugins/" "$tpm/bin/install_plugins" >/dev/null 2>&1; then
      print_success "tmux plugins installed"
    else
      print_warning "tmux plugin install failed — press prefix + I inside tmux"
    fi
  fi
}

# tealdeer (`tldr`) ships without pages; download them once.
setup_tldr() {
  command_exists tldr || return 0
  if tldr --list >/dev/null 2>&1; then
    print_success "tldr pages present"
  else
    if run tldr --update >/dev/null 2>&1; then
      print_success "tldr pages downloaded"
    else
      print_warning "tldr pages could not be downloaded — run: tldr --update"
    fi
  fi
}

setup_nvim() {
  command_exists nvim || { print_warning "nvim not found — skipped plugin sync"; return; }
  if run nvim --headless "+Lazy! restore" +qa >/dev/null 2>&1; then
    print_success "neovim plugins match lazy-lock.json"
  else
    print_warning "neovim plugin restore failed — open nvim and run :Lazy restore"
  fi
}

setup_theme() {
  local state="$XDG_STATE_HOME/dotfiles/theme/name"
  if [[ ! -f $state ]]; then
    run "$DOTFILES/home/bin/.local/bin/theme" gruvbox >/dev/null
  fi
  local name=gruvbox
  [[ -f $state ]] && name=$(<"$state")
  print_success "theme: $name   $(dimmed "switch with: theme <name>")"
  set_step_summary "zsh · antidote · tmux plugins · nvim plugins · theme $name"
}
