# shellcheck shell=bash
# System packages per platform. Everything here is safe to re-run.

install_packages() {
  case $DOTFILES_OS in
    macos)  _install_packages_macos ;;
    arch)   _install_packages_arch ;;
    fedora) _install_packages_fedora ;;
    debian) _install_packages_debian ;;
  esac

  if is_linux; then
    _install_mise_linux
    _install_wrk_linux
  fi
}

# --- macOS -------------------------------------------------------------------

_install_packages_macos() {
  if ! xcode-select -p >/dev/null 2>&1; then
    print_info "installing Xcode Command Line Tools (a dialog will open)…"
    run xcode-select --install || true
    if [[ $DRY_RUN != 1 ]]; then
      until xcode-select -p >/dev/null 2>&1; do
        sleep 5
      done
    fi
  fi

  if ! command_exists brew; then
    print_info "installing Homebrew…"
    run /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi

  # Apple Silicon Homebrew wins; /usr/local is only used on Intel Macs (an
  # Intel/Rosetta install there, e.g. for `ibrew`, must not take over PATH).
  if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [[ -x /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi

  _brew_bundle "$DOTFILES/packages/Brewfile"
  if [[ ${WITH_EXTRA:-0} == 1 ]]; then
    _brew_bundle "$DOTFILES/packages/Brewfile.extra"
  fi
}

# Entries `brew bundle check` reports as missing, one name per line.
_brew_missing_entries() {
  local brewfile=$1
  brew bundle check --no-upgrade --verbose --file "$brewfile" 2>&1 \
    | sed -nE 's/^→ [A-Za-z]+ (.+) needs to be [a-z]+\.?$/\1/p' || true
}

# brew bundle with a summary before (what is missing) and after (what got
# installed). Homebrew's own output goes straight to the terminal: it draws its
# live, parallel-download progress only when stdout is a TTY.
_brew_bundle() {
  local brewfile=$1
  local started_at=$SECONDS exit_status=0

  local total_entries
  total_entries=$(grep -cE '^(tap|brew|cask|mas) ' "$brewfile")
  local missing_before=() entry_name
  while IFS= read -r entry_name; do
    if [[ -n $entry_name ]]; then
      missing_before+=("$entry_name")
    fi
  done < <(_brew_missing_entries "$brewfile")

  if [[ ${#missing_before[@]} -eq 0 ]]; then
    print_success "$(basename "$brewfile"): all $total_entries entries already installed"
    set_step_summary "Homebrew: all $total_entries already installed"
    return
  fi
  print_info "$(basename "$brewfile"): $total_entries entries — $((total_entries - ${#missing_before[@]})) already installed, ${#missing_before[@]} to install:"
  print_in_columns "${missing_before[@]}"

  # --no-upgrade: install what's missing, leave installed packages alone
  # (upgrade deliberately with `brew upgrade`).
  run brew bundle --no-upgrade --file "$brewfile" || exit_status=$?
  if [[ $DRY_RUN == 1 ]]; then
    return
  fi

  local missing_after=()
  while IFS= read -r entry_name; do
    if [[ -n $entry_name ]]; then
      missing_after+=("$entry_name")
    fi
  done < <(_brew_missing_entries "$brewfile")

  local installed_count=$(( ${#missing_before[@]} - ${#missing_after[@]} ))
  if (( installed_count < 0 )); then
    installed_count=0
  fi
  print_success "installed $installed_count/${#missing_before[@]} in $(format_duration $((SECONDS - started_at)))"
  set_step_summary "Homebrew: $total_entries entries, $installed_count newly installed"

  if [[ ${#missing_after[@]} -gt 0 ]]; then
    print_warning "still missing (see the errors above):"
    print_in_columns "${missing_after[@]}" >&2
    exit_with_error "$(basename "$brewfile") incomplete — fix the errors above and rerun $DOTFILES_COMMAND packages"
  fi
  if (( exit_status != 0 )); then
    print_warning "brew bundle exited with $exit_status but everything is installed"
  fi
}

# --- Arch ----------------------------------------------------------------------

_install_packages_arch() {
  # shellcheck disable=SC2046
  run_as_root pacman -Syu --needed --noconfirm $(read_package_list "$DOTFILES/packages/arch.txt")
  print_success "pacman packages installed"
  set_step_summary "pacman: $(read_package_list "$DOTFILES/packages/arch.txt" | wc -l | tr -d ' ') packages"
}

# --- Fedora --------------------------------------------------------------------

_install_packages_fedora() {
  run_as_root dnf -y install dnf-plugins-core
  if ! dnf copr list 2>/dev/null | grep -q 'wezfurlong/wezterm-nightly'; then
    run_as_root dnf -y copr enable wezfurlong/wezterm-nightly
  fi

  # shellcheck disable=SC2046
  run_as_root dnf -y install $(read_package_list "$DOTFILES/packages/fedora.txt") wezterm
  print_success "dnf packages installed"
  set_step_summary "dnf: $(read_package_list "$DOTFILES/packages/fedora.txt" | wc -l | tr -d ' ') packages + WezTerm"
}

# --- Debian / Ubuntu ---------------------------------------------------------

_install_packages_debian() {
  export DEBIAN_FRONTEND=noninteractive
  run_as_root apt-get update -qq
  # shellcheck disable=SC2046
  run_as_root apt-get install -y -qq $(read_package_list "$DOTFILES/packages/debian.txt")

  # en_US.UTF-8 must exist or zsh/tmux complain about the locale.
  if ! locale -a 2>/dev/null | grep -qi '^en_US\.utf-\?8$'; then
    run_as_root sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
    run_as_root locale-gen
  fi

  # WezTerm's own apt repository (https://wezterm.org/install/linux.html)
  if [[ ! -f /etc/apt/sources.list.d/wezterm.list ]]; then
    run_as_root install -d -m 0755 /etc/apt/keyrings
    download_file https://apt.fury.io/wez/gpg.key /tmp/wezterm.gpg.key
    run_as_root gpg --yes --dearmor -o /etc/apt/keyrings/wezterm-fury.gpg /tmp/wezterm.gpg.key
    run_as_root chmod 644 /etc/apt/keyrings/wezterm-fury.gpg
    echo 'deb [signed-by=/etc/apt/keyrings/wezterm-fury.gpg] https://apt.fury.io/wez/ * *' \
      | write_root_file /etc/apt/sources.list.d/wezterm.list
    run_as_root apt-get update -qq
  fi
  run_as_root apt-get install -y -qq wezterm

  print_success "apt packages installed"
  set_step_summary "apt: $(read_package_list "$DOTFILES/packages/debian.txt" | wc -l | tr -d ' ') packages + WezTerm"
}

# --- mise on Linux -------------------------------------------------------------

# Arch packages mise; elsewhere use the official installer (~/.local/bin/mise,
# updated with `mise self-update`).
_install_mise_linux() {
  if command_exists mise || [[ -x $HOME/.local/bin/mise ]]; then
    print_success "mise present"
    return
  fi

  print_info "installing mise…"
  if [[ $DRY_RUN == 1 ]]; then
    run sh -c 'curl -fsSL https://mise.run | sh'
  else
    curl -fsSL https://mise.run | MISE_QUIET=1 sh
  fi
  print_success "mise installed"
}

# wrk (HTTP benchmarking): Debian packages it (packages/debian.txt); Arch only
# has it in the AUR and Fedora not at all, and upstream publishes source only,
# so build the pinned release there into ~/.local/bin.
WRK_VERSION="${WRK_VERSION:-4.2.0}"
_install_wrk_linux() {
  if command_exists wrk; then
    print_success "wrk present"
    return 0
  fi
  if [[ $DOTFILES_OS == debian ]]; then
    return 0
  fi

  print_info "building wrk $WRK_VERSION from source…"
  local source_directory="$XDG_CACHE_HOME/dotfiles/wrk-$WRK_VERSION"
  run rm -rf "$source_directory"
  run git clone --quiet --depth 1 --branch "$WRK_VERSION" https://github.com/wg/wrk.git "$source_directory"
  if run make -C "$source_directory" -j"$(nproc 2>/dev/null || echo 2)" >/dev/null 2>&1; then
    run install -m 0755 "$source_directory/wrk" "$HOME/.local/bin/wrk"
    print_success "wrk $WRK_VERSION built into ~/.local/bin"
  else
    print_warning "wrk build failed — see: make -C $(path_with_tilde "$source_directory")"
  fi
}
