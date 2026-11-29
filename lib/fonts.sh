# shellcheck shell=bash
# JetBrainsMono Nerd Font (ligatures included; the "NL" variant is the one
# without). macOS gets it from the Brewfile cask; Linux downloads the same
# pinned release so every machine renders identically.

NERD_FONTS_VERSION="${NERD_FONTS_VERSION:-v3.4.0}"

install_fonts() {
  if is_macos; then
    print_success "JetBrainsMono Nerd Font (Homebrew cask)"
    set_step_summary "JetBrainsMono Nerd Font"
    return
  fi

  local font_directory="$XDG_DATA_HOME/fonts/JetBrainsMonoNerdFont"
  local version_file="$font_directory/.version"
  if [[ -f $version_file && $(<"$version_file") == "$NERD_FONTS_VERSION" ]]; then
    print_success "JetBrainsMono Nerd Font $NERD_FONTS_VERSION present"
    set_step_summary "JetBrainsMono Nerd Font $NERD_FONTS_VERSION"
    return
  fi

  local download_directory
  download_directory=$(mktemp -d)
  download_file "https://github.com/ryanoasis/nerd-fonts/releases/download/$NERD_FONTS_VERSION/JetBrainsMono.tar.xz" "$download_directory/JetBrainsMono.tar.xz"
  run rm -rf "$font_directory"
  run mkdir -p "$font_directory"
  run tar -xJf "$download_directory/JetBrainsMono.tar.xz" -C "$font_directory" --wildcards '*.ttf'
  if [[ $DRY_RUN != 1 ]]; then
    printf '%s\n' "$NERD_FONTS_VERSION" >"$version_file"
  fi
  rm -rf "$download_directory"

  if command_exists fc-cache; then
    run fc-cache -f "$font_directory" >/dev/null
  fi

  print_success "JetBrainsMono Nerd Font $NERD_FONTS_VERSION installed to $(path_with_tilde "$font_directory")"
  set_step_summary "JetBrainsMono Nerd Font $NERD_FONTS_VERSION"
}
