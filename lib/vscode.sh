# shellcheck shell=bash
# VS Code: settings and keybindings from vscode/ (linked), extensions from
# vscode/extensions.txt. VS Code's user folder differs per OS, which stow's
# mirror-of-$HOME layout can't express, so the two files are linked directly.
# VS Code writes through the links, so changes made in its UI land in the repo.

VSCODE_REPOSITORY_DIRECTORY="$DOTFILES/vscode"
VSCODE_FILES=(settings.json keybindings.json)

vscode_user_directory() {
  if is_macos; then
    printf '%s' "$HOME/Library/Application Support/Code/User"
  else
    printf '%s' "$XDG_CONFIG_HOME/Code/User"
  fi
}

# The `code` command line tool, or nothing when VS Code is not installed.
_vscode_command() {
  if command_exists code; then
    command -v code
  elif [[ -x "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" ]]; then
    printf '%s' "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"
  fi
}

_vscode_wanted_extensions() {
  read_package_list "$VSCODE_REPOSITORY_DIRECTORY/extensions.txt" | tr '[:upper:]' '[:lower:]'
}

link_vscode() {
  local user_directory
  user_directory=$(vscode_user_directory)
  run mkdir -p "$user_directory"

  local file_name target linked_count=0
  for file_name in "${VSCODE_FILES[@]}"; do
    target="$user_directory/$file_name"
    if _links_into_repository "$target"; then
      continue
    fi
    if [[ -e $target || -L $target ]]; then
      backup "$target"
    fi
    run ln -s "$VSCODE_REPOSITORY_DIRECTORY/$file_name" "$target"
    linked_count=$((linked_count + 1))
  done

  if (( linked_count == 0 )); then
    print_success "VS Code: settings and keybindings linked (already)"
  else
    print_success "VS Code: settings and keybindings linked"
  fi
}

unlink_vscode() {
  local user_directory file_name
  user_directory=$(vscode_user_directory)
  for file_name in "${VSCODE_FILES[@]}"; do
    if _links_into_repository "$user_directory/$file_name"; then
      run rm "$user_directory/$file_name"
    fi
  done
}

# Install the extensions from the list that are missing. Never removes any;
# `dotctl prune` lists the extras.
install_vscode_extensions() {
  local vscode_command
  vscode_command=$(_vscode_command)
  if [[ -z $vscode_command ]]; then
    print_info "VS Code not installed — skipped extensions"
    return 0
  fi

  local installed_extensions missing_extensions=() extension_id
  installed_extensions=" $("$vscode_command" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' | tr '\n' ' ') "
  while IFS= read -r extension_id; do
    if [[ $installed_extensions != *" $extension_id "* ]]; then
      missing_extensions+=("$extension_id")
    fi
  done < <(_vscode_wanted_extensions)

  if [[ ${#missing_extensions[@]} -eq 0 ]]; then
    print_success "VS Code: all $(_vscode_wanted_extensions | wc -l | tr -d ' ') extensions installed"
    return 0
  fi

  print_info "VS Code: installing ${#missing_extensions[@]} extensions…"
  for extension_id in "${missing_extensions[@]}"; do
    if ! run "$vscode_command" --install-extension "$extension_id" --force >/dev/null 2>&1; then
      print_warning "could not install $extension_id"
    fi
  done
  print_success "VS Code: extensions installed"
}

# Extensions installed but not in vscode/extensions.txt (for prune / doctor).
vscode_extra_extensions() {
  local vscode_command
  vscode_command=$(_vscode_command)
  if [[ -z $vscode_command ]]; then
    return 0
  fi
  "$vscode_command" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' | grep -v -x -F -f <(_vscode_wanted_extensions) || true
}
