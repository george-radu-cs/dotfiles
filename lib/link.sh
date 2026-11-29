# shellcheck shell=bash
# Symlink packages from home/ into $HOME with GNU Stow.
#
# Each directory in home/ is a stow package that mirrors $HOME. Anything already
# sitting where a link should go is moved to $BACKUP_DIRECTORY first, never deleted.
# Every move/creation is recorded in $BACKUP_DIRECTORY/.manifest so `restore` can undo it.

# One folder per run; a suffix keeps two runs in the same second apart.
if [[ -z ${BACKUP_DIRECTORY:-} ]]; then
  BACKUP_DIRECTORY="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"
  _backup_suffix=2
  while [[ -e $BACKUP_DIRECTORY ]]; do
    BACKUP_DIRECTORY="${BACKUP_DIRECTORY%-[0-9]}-$_backup_suffix"
    _backup_suffix=$((_backup_suffix + 1))
  done
  unset _backup_suffix
fi

# Packages linked everywhere. Order does not matter.
LINK_PACKAGES=(zsh git nvim tmux wezterm starship mise lazygit fastfetch vim ideavim latex bin)

# Pre-1.0 zsh setup kept everything in $HOME. With ZDOTDIR these are dead files,
# so move them out of the way to avoid confusion.
LEGACY_FILES=(
  .zshrc .zprofile .zlogin .p10k.zsh .macos.zsh .brew.zsh .debian.zsh
  .systemd.zsh .kubectl.zsh .freebsd.zsh .fzf.zsh
)

# Leftovers of the old setup that nothing uses anymore (`clean`). Globs, relative
# to $HOME. They are moved to a backup folder like everything else, not deleted.
CLEAN_PATHS=(
  '.zcompdump*' .p10k.zsh.bak .save_p10k.zsh .zprofile.bak .zprofile.pysave
  .fzf.bash .iterm2_shell_integration.zsh
  .local/share/zinit .tmux .config/nvim.bak .config/neofetch
  '.cache/p10k-*' .cache/zinit
)

# Parents shared with other programs: link inside them, never replace them.
SHARED_PARENT_DIRECTORIES=" .config .local .local/bin .local/share "

# Portable `realpath` (macOS ships no readlink -f before 13): resolves parent
# directory links and then follows the final component's symlink chain.
_resolve_symlinks() {
  local path=$1 parent_directory base_name link_target
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if ! parent_directory=$(cd "$(dirname "$path")" 2>/dev/null && pwd -P); then
      printf '%s\n' "$path"
      return
    fi
    base_name=$(basename "$path")
    path="$parent_directory/$base_name"

    if [[ ! -L $path ]]; then
      break
    fi
    link_target=$(readlink "$path")
    if [[ $link_target == /* ]]; then
      path=$link_target
    else
      path="$parent_directory/$link_target"
    fi
  done
  printf '%s\n' "$path"
}

# Record one action ("moved", "created" or "copied") for `restore`.
_record_in_manifest() {
  local action=$1 relative_path=$2
  if [[ $DRY_RUN == 1 ]]; then
    return 0
  fi
  mkdir -p "$BACKUP_DIRECTORY"
  printf '%s\t%s\n' "$action" "$relative_path" >>"$BACKUP_DIRECTORY/.manifest"
}

# Move a file or folder out of the way into the backup folder.
backup() {
  local target=$1
  local relative_path=${1#"$HOME"/}
  run mkdir -p "$(dirname "$BACKUP_DIRECTORY/$relative_path")"
  run mv "$target" "$BACKUP_DIRECTORY/$relative_path"
  _record_in_manifest moved "$relative_path"
  BACKED_UP_COUNT=$(( ${BACKED_UP_COUNT:-0} + 1 ))
  print_warning "backed up ~/$relative_path → $(path_with_tilde "$BACKUP_DIRECTORY")/$relative_path"
}

# Is $1 a symlink that already resolves into this repo?
_links_into_repository() {
  local path=$1
  if [[ ! -L $path ]]; then
    return 1
  fi
  [[ $(_resolve_symlinks "$path") == "$(cd "$DOTFILES" && pwd -P)"/* ]]
}

# Move anything that would block stow. Stow "folds" a package directory into a
# single symlink when the target directory does not exist yet (e.g.
# ~/.config/nvim → repo), so we check the top-level entry of every package path
# first and only descend when it is a real directory we need to merge into.
_clear_conflicts() {
  local package_name=$1
  local package_directory="$DOTFILES/home/$package_name"
  local entry relative_path target
  while IFS= read -r -d '' entry; do
    relative_path=${entry#"$package_directory"/}
    target="$HOME/$relative_path"

    if _links_into_repository "$target"; then
      continue
    elif [[ -L $target ]]; then
      backup "$target"                       # foreign or dangling symlink
    elif [[ -d $target && -d $entry ]]; then
      # Shared parents like ~/.config or ~/.local/bin: keep, look inside.
      if [[ $SHARED_PARENT_DIRECTORIES == *" $relative_path "* ]]; then
        _clear_conflicts_in "$package_name" "$relative_path"
      else
        backup "$target"                     # e.g. an old ~/.config/nvim
      fi
    elif [[ -e $target ]]; then
      backup "$target"
    fi
  done < <(find "$package_directory" -mindepth 1 -maxdepth 1 ! -name .DS_Store -print0)
}

_clear_conflicts_in() {
  local package_name=$1 parent_path=$2
  local search_directory="$DOTFILES/home/$package_name/$parent_path"
  local entry relative_path target
  while IFS= read -r -d '' entry; do
    relative_path=${entry#"$DOTFILES/home/$package_name"/}
    target="$HOME/$relative_path"

    if _links_into_repository "$target"; then
      continue
    elif [[ -d $target && ! -L $target && -d $entry && $SHARED_PARENT_DIRECTORIES == *" $relative_path "* ]]; then
      _clear_conflicts_in "$package_name" "$relative_path"
    elif [[ -e $target || -L $target ]]; then
      backup "$target"
    fi
  done < <(find "$search_directory" -mindepth 1 -maxdepth 1 ! -name .DS_Store -print0)
}

link_package() {
  local package_name=$1
  if [[ ! -d $DOTFILES/home/$package_name ]]; then
    exit_with_error "unknown package: $package_name"
  fi
  _clear_conflicts "$package_name"
  run stow --dir "$DOTFILES/home" --target "$HOME" --ignore='\.DS_Store' --restow "$package_name"
}

unlink_package() {
  local package_name=$1
  run stow --dir "$DOTFILES/home" --target "$HOME" --ignore='\.DS_Store' --delete "$package_name"
  print_success "unlinked $package_name"
}

link_all() {
  if ! command_exists stow; then
    if [[ $DRY_RUN != 1 ]]; then
      exit_with_error "GNU stow is not installed (run the packages step first)"
    fi
    print_warning "stow not installed yet (dry run) — showing what would be linked"
  fi

  # Make sure shared parents exist so stow folds at the app level, not at
  # ~/.config or ~/.local as a whole.
  run mkdir -p "$XDG_CONFIG_HOME" "$HOME/.local/bin" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"

  local legacy_file
  for legacy_file in "${LEGACY_FILES[@]}"; do
    if [[ -e $HOME/$legacy_file || -L $HOME/$legacy_file ]] && ! _links_into_repository "$HOME/$legacy_file"; then
      backup "$HOME/$legacy_file"
    fi
  done

  # An old ~/.gitconfig wins over ~/.config/git/config. Keep its contents as the
  # untracked local override so work includeIf rules etc. survive.
  # Whether config.local already exists is only known after linking (before,
  # ~/.config/git may not point into the repo yet), so decide afterwards.
  if [[ -f $HOME/.gitconfig && ! -L $HOME/.gitconfig ]]; then
    backup "$HOME/.gitconfig"
    _old_gitconfig_backup="$BACKUP_DIRECTORY/.gitconfig"
  fi

  local package_name
  for package_name in "${LINK_PACKAGES[@]}"; do
    link_package "$package_name"
  done
  print_success "linked ${#LINK_PACKAGES[@]} packages into $(path_with_tilde "$HOME")"
  print_in_columns "${LINK_PACKAGES[@]}"
  if (( ${BACKED_UP_COUNT:-0} > 0 )); then
    set_step_summary "${#LINK_PACKAGES[@]} packages linked · ${BACKED_UP_COUNT} old files backed up"
  else
    set_step_summary "${#LINK_PACKAGES[@]} packages linked"
  fi

  if [[ -n ${_old_gitconfig_backup:-} ]]; then
    local git_local_config="$XDG_CONFIG_HOME/git/config.local"
    if [[ -e $git_local_config ]]; then
      # Never overwrite an existing config.local (it holds identities and work rules).
      print_warning "kept the existing ~/.config/git/config.local; your old ~/.gitconfig is in $(path_with_tilde "$_old_gitconfig_backup")"
    else
      run cp "$_old_gitconfig_backup" "$git_local_config"
      _record_in_manifest created "$git_local_config"
      print_warning "old ~/.gitconfig copied to ~/.config/git/config.local (untracked) — trim what the repo config already sets"
    fi
  fi
}

unlink_all() {
  if ! command_exists stow; then
    exit_with_error "GNU stow is not installed"
  fi

  local package_name
  for package_name in "${LINK_PACKAGES[@]}"; do
    unlink_package "$package_name"
  done
  if declare -F unlink_vscode >/dev/null; then
    unlink_vscode
  fi
}

# Move old-setup leftovers (CLEAN_PATHS) into a backup folder.
clean_legacy() {
  local pattern path found_any=0
  for pattern in "${CLEAN_PATHS[@]}"; do
    # shellcheck disable=SC2206  # intentional glob expansion
    local matches=($HOME/$pattern)
    for path in "${matches[@]}"; do
      if [[ ! -e $path && ! -L $path ]]; then
        continue                              # unmatched glob stays literal
      fi
      if _links_into_repository "$path"; then
        continue
      fi
      backup "$path"
      found_any=1
    done
  done

  if [[ $found_any != 1 ]]; then
    print_success "nothing to clean"
  fi
}

# Backup folders that `restore` can bring back (they have a manifest).
_list_backups() {
  local backup_folder
  for backup_folder in "$HOME"/.dotfiles-backup/*/; do
    if [[ -f $backup_folder.manifest ]]; then
      printf '%s\n' "${backup_folder%/}"
    fi
  done
  return 0
}

# $HOME-relative paths this repo manages: each package's top-level entries
# (descending into shared parents like ~/.config), old-setup files, history.
_package_paths() {
  local search_directory=$1 path_prefix=$2
  local entry relative_path
  while IFS= read -r -d '' entry; do
    relative_path="$path_prefix$(basename "$entry")"
    if [[ -d $entry && $SHARED_PARENT_DIRECTORIES == *" $relative_path "* ]]; then
      _package_paths "$entry" "$relative_path/"
    else
      printf '%s\n' "$relative_path"
    fi
  done < <(find "$search_directory" -mindepth 1 -maxdepth 1 ! -name .DS_Store -print0)
}

_managed_paths() {
  local package_name
  for package_name in "${LINK_PACKAGES[@]}"; do
    _package_paths "$DOTFILES/home/$package_name" ""
  done
  printf '%s\n' "${LEGACY_FILES[@]}" .gitconfig .zsh_history .local/state/zsh/history

  if declare -F vscode_user_directory >/dev/null; then
    local user_directory file_name
    user_directory=$(vscode_user_directory)
    for file_name in "${VSCODE_FILES[@]}"; do
      printf '%s\n' "${user_directory#"$HOME"/}/$file_name"
    done
  fi
}

# Snapshot the current config without touching it. Linked files are stored with
# their real contents, so the snapshot stays valid even if the repo changes.
backup_config() {
  local relative_path source_path copied_count=0
  while IFS= read -r relative_path; do
    source_path="$HOME/$relative_path"
    if [[ ! -e $source_path ]]; then
      continue                                # missing or dangling link
    fi

    run mkdir -p "$(dirname "$BACKUP_DIRECTORY/$relative_path")"
    if ! run cp -RL "$source_path" "$BACKUP_DIRECTORY/$relative_path"; then
      print_warning "could not copy ~/$relative_path"
      continue
    fi
    _record_in_manifest copied "$relative_path"
    copied_count=$((copied_count + 1))
  done < <(_managed_paths | sort -u)

  print_success "backed up $copied_count paths → $(path_with_tilde "$BACKUP_DIRECTORY")"
}

# Undo `link` / `clean`, or go back to a `backup` snapshot: remove the links,
# delete files bootstrap created, and put back everything in the manifest.
# Whatever is in the way is itself backed up first, so a restore can be undone.
restore_backup() {
  local restore_directory=${1:-}
  if [[ -z $restore_directory ]]; then
    restore_directory=$(_list_backups | sort | tail -n 1)
    if [[ -z $restore_directory ]]; then
      exit_with_error "no backups with a manifest in ~/.dotfiles-backup"
    fi
  fi
  if [[ $restore_directory != /* ]]; then
    restore_directory="$HOME/.dotfiles-backup/$restore_directory"
  fi
  if [[ ! -f $restore_directory/.manifest ]]; then
    exit_with_error "no manifest in $(path_with_tilde "$restore_directory") (already restored?)"
  fi

  print_info "restoring from $(path_with_tilde "$restore_directory")"
  unlink_all

  local action relative_path backed_up_path home_path
  # newest entries first, so nested moves unwind in the right order
  while IFS=$'\t' read -r action relative_path; do
    case $action in
      created)
        if [[ -e $relative_path ]]; then
          run rm -f "$relative_path"
          print_success "removed $(path_with_tilde "$relative_path")"
        fi
        ;;
      moved)
        backed_up_path="$restore_directory/$relative_path"
        home_path="$HOME/$relative_path"
        if [[ ! -e $backed_up_path && ! -L $backed_up_path ]]; then
          print_warning "missing in backup: $relative_path"
          continue
        fi
        if [[ -L $home_path ]] && _links_into_repository "$home_path"; then
          run rm "$home_path"
        fi
        if [[ -d $home_path && ! -L $home_path ]]; then
          rmdir "$home_path" 2>/dev/null || true
        fi
        if [[ -e $home_path || -L $home_path ]]; then
          print_warning "skipped ~/$relative_path: something new is there"
          continue
        fi
        run mkdir -p "$(dirname "$home_path")"
        run mv "$backed_up_path" "$home_path"
        print_success "restored ~/$relative_path"
        ;;
      copied)
        backed_up_path="$restore_directory/$relative_path"
        home_path="$HOME/$relative_path"
        if [[ ! -e $backed_up_path ]]; then
          print_warning "missing in backup: $relative_path"
          continue
        fi
        if [[ -L $home_path ]] && _links_into_repository "$home_path"; then
          run rm "$home_path"
        fi
        if [[ -e $home_path || -L $home_path ]]; then
          backup "$home_path"
        fi
        run mkdir -p "$(dirname "$home_path")"
        run cp -RP "$backed_up_path" "$home_path"
        print_success "restored ~/$relative_path"
        ;;
    esac
  done < <(awk '{ lines[NR] = $0 } END { for (line_number = NR; line_number > 0; line_number--) print lines[line_number] }' "$restore_directory/.manifest")

  # Snapshots (`backup`) stay restorable; moved-out backups are now empty.
  if [[ $DRY_RUN != 1 ]] && ! grep -q '^copied' "$restore_directory/.manifest"; then
    mv "$restore_directory/.manifest" "$restore_directory/.manifest.restored"
  fi
  print_success "restore complete (backup folder kept: $(path_with_tilde "$restore_directory"))"
  if [[ -f $BACKUP_DIRECTORY/.manifest ]]; then
    print_info "what was replaced is in $(path_with_tilde "$BACKUP_DIRECTORY") ($DOTFILES_COMMAND restore undoes this)"
  fi
  return 0
}

# Report files whose links are missing or point somewhere else.
check_links() {
  local package_name package_directory file relative_path has_problems=0
  for package_name in "${LINK_PACKAGES[@]}"; do
    package_directory="$DOTFILES/home/$package_name"
    while IFS= read -r -d '' file; do
      relative_path=${file#"$package_directory"/}
      if [[ $(_resolve_symlinks "$HOME/$relative_path") != "$(_resolve_symlinks "$file")" ]]; then
        print_warning "not linked: ~/$relative_path ($package_name)"
        has_problems=1
      fi
    done < <(find "$package_directory" -type f ! -name .DS_Store -print0)
  done

  if declare -F vscode_user_directory >/dev/null; then
    local user_directory file_name
    user_directory=$(vscode_user_directory)
    for file_name in "${VSCODE_FILES[@]}"; do
      if ! _links_into_repository "$user_directory/$file_name"; then
        print_warning "not linked: $(path_with_tilde "$user_directory/$file_name") (vscode)"
        has_problems=1
      fi
    done
  fi

  if [[ $has_problems == 0 ]]; then
    print_success "all packages linked"
  fi
  return $has_problems
}
