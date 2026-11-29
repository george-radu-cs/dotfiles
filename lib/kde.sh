# shellcheck shell=bash
# KDE Plasma (Linux): Plasma settings kept in kde/.
#
# Plasma rewrites its config files by replacing them, which breaks symlinks, so
# these files are copied rather than linked:
#   dotctl kde-save   copy this machine's Plasma settings into kde/
#   dotctl kde        copy kde/ back into ~/.config (old files are backed up)

KDE_DIRECTORY="$DOTFILES/kde"

# Settings worth carrying between machines. Machine-specific state (window
# positions, recent files, caches) is deliberately left out.
KDE_FILES=(
  kdeglobals                                   # colour scheme, fonts, icons, shortcuts scheme
  kglobalshortcutsrc                           # global keyboard shortcuts
  kwinrc                                       # window manager, virtual desktops, effects
  kwinrulesrc                                  # per-window rules
  kxkbrc                                       # keyboard layouts
  kcminputrc                                   # mouse, touchpad, key repeat
  krunnerrc                                    # KRunner (the Alfred equivalent)
  kscreenlockerrc                              # lock screen
  ksmserverrc                                  # session: restore apps, logout
  plasma-localerc                              # language, formats
  dolphinrc                                    # file manager
  plasma-org.kde.plasma.desktop-appletsrc      # panels and widgets
  plasmashellrc                                # panel sizes
)

running_in_kde_session() {
  [[ ${XDG_CURRENT_DESKTOP:-} == *KDE* || -n ${KDE_FULL_SESSION:-} ]]
}

# --- Plasma settings -----------------------------------------------------------

kde_save() {
  if ! is_linux; then
    exit_with_error "kde-save runs on a Linux machine with KDE Plasma"
  fi
  if ! running_in_kde_session; then
    print_warning "this session does not look like KDE Plasma; saving whatever files exist"
  fi

  run mkdir -p "$KDE_DIRECTORY"
  local file_name saved_count=0
  for file_name in "${KDE_FILES[@]}"; do
    if [[ -f $XDG_CONFIG_HOME/$file_name ]]; then
      run cp "$XDG_CONFIG_HOME/$file_name" "$KDE_DIRECTORY/$file_name"
      saved_count=$((saved_count + 1))
    fi
  done

  print_success "saved $saved_count Plasma settings files to $(path_with_tilde "$KDE_DIRECTORY") — review and commit them (dots)"
}

kde_apply() {
  if is_macos; then
    print_success "KDE: nothing to do on macOS"
    set_step_summary "skipped (macOS)"
    return 0
  fi

  if [[ ! -d $KDE_DIRECTORY ]] || [[ -z $(ls -A "$KDE_DIRECTORY" 2>/dev/null) ]]; then
    print_info "KDE: no saved settings yet — run $DOTFILES_COMMAND kde-save on a configured machine"
    set_step_summary "no saved settings"
    return 0
  fi

  local file_name applied_count=0
  for file_name in "${KDE_FILES[@]}"; do
    if [[ ! -f $KDE_DIRECTORY/$file_name ]]; then
      continue
    fi
    if [[ -f $XDG_CONFIG_HOME/$file_name ]] && cmp -s "$KDE_DIRECTORY/$file_name" "$XDG_CONFIG_HOME/$file_name"; then
      continue
    fi

    if [[ -e $XDG_CONFIG_HOME/$file_name ]]; then
      backup "$XDG_CONFIG_HOME/$file_name"
    fi
    run cp "$KDE_DIRECTORY/$file_name" "$XDG_CONFIG_HOME/$file_name"
    applied_count=$((applied_count + 1))
  done

  if (( applied_count > 0 )); then
    print_success "KDE: applied $applied_count settings files — log out and back in to load them"
    set_step_summary "$applied_count settings files applied"
  else
    print_success "KDE: settings already match the repo"
    set_step_summary "settings up to date"
  fi
}
