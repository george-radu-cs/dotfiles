# Plugins via antidote. The plugin lists compile into static files that are
# only rebuilt when a list changes, so normal startup just sources them.
#
#   plugins.txt       loaded before compinit (fpath, oh-my-zsh pieces)
#   plugins.post.txt  loaded after compinit (fzf-tab, autosuggestions, highlighting)
#
# Update plugins: `antidote update`, then `exec zsh`.

export ANTIDOTE_HOME="$XDG_CACHE_HOME/antidote"
_antidote_directory="$XDG_DATA_HOME/antidote"

# oh-my-zsh plugins expect these; we load single plugins, not the framework.
export ZSH_CACHE_DIR="$XDG_CACHE_HOME/zsh/omz"
mkdir -p "$ZSH_CACHE_DIR/completions" 2>/dev/null
fpath=(
  "$ZDOTDIR/completions"              # completions shipped with this repo
  "$ZSH_CACHE_DIR/completions"
  "$XDG_CACHE_HOME/zsh/completions"
  $HOME/.docker/completions(N-/)     # Docker Desktop (macOS)
  $fpath
)

# Plugins may call compdef before compinit exists; queue those calls and
# replay them after compinit (conf.d/30-completion.zsh).
typeset -ga _deferred_compdef_calls
compdef() {
  _deferred_compdef_calls+=("${(j: :)${(q)@}}")
}

# antidote `conditional:` helpers (see plugins*.txt)
_aws_cli_installed() {
  (( $+commands[aws] ))
}

# The aws plugin would add $(aws_prompt_info) to RPROMPT; starship covers it.
SHOW_AWS_PROMPT=false

if [[ ! -d $_antidote_directory ]]; then
  print -P "%F{yellow}installing antidote…%f"
  git clone --depth=1 --quiet https://github.com/mattmc3/antidote.git "$_antidote_directory"
fi

# Build (if stale) and source a static bundle for one plugin list.
_load_antidote_bundle() {
  local plugin_list=$ZDOTDIR/$1
  local bundle_file=$XDG_CACHE_HOME/zsh/${1:r}.zsh
  if [[ ! $bundle_file -nt $plugin_list ]]; then
    if (( ! $+functions[antidote] )); then
      source "$_antidote_directory/antidote.zsh"
    fi
    antidote bundle <"$plugin_list" >|"$bundle_file"
  fi
  source "$bundle_file"
}

_load_antidote_bundle plugins.txt
