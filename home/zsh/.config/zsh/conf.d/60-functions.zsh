# Small helpers.

# dots            → lazygit in the dotfiles repo (stage, commit, push)
# dots <git args> → git in the dotfiles repo, e.g. `dots status`, `dots pull`
dots() {
  if (( $# )); then
    git -C "$DOTFILES" "$@"
  elif (( $+commands[lazygit] )); then
    lazygit -p "$DOTFILES"
  else
    cd "$DOTFILES"
  fi
}

mkcd() {
  local directory=$1
  if mkdir -p -- "$directory"; then
    cd -- "$directory"
  fi
}

# yazi file manager; cd into the last directory on exit.
y() {
  local last_directory_file last_directory
  last_directory_file=$(mktemp -t yazi-cwd.XXXXXX)
  yazi "$@" --cwd-file="$last_directory_file"

  last_directory=$(<"$last_directory_file")
  if [[ -n $last_directory && $last_directory != $PWD ]]; then
    cd -- "$last_directory"
  fi
  rm -f -- "$last_directory_file"
}

# Startup time, 10 runs (timed by zsh itself; /usr/bin/time isn't everywhere).
zbench() {
  zmodload zsh/datetime
  local run_number started_at
  for run_number in {1..10}; do
    started_at=$EPOCHREALTIME
    zsh -i -c exit >/dev/null 2>&1
    printf '%.3fs\n' $(( EPOCHREALTIME - started_at ))
  done
}
