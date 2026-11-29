# Completion: cached tool completions → compinit (once) → post plugins.

# Generate a completion file for a tool, refreshed only when the binary changes.
# (Replaces `source <(tool completion zsh)` running on every shell start.)
_cache_completion() {
  local tool_name=$1
  shift
  if (( ! $+commands[$tool_name] )); then
    return
  fi

  local completion_file=$XDG_CACHE_HOME/zsh/completions/_$tool_name
  local tool_binary=$commands[$tool_name]
  local binary_record=$XDG_CACHE_HOME/zsh/completions/.$tool_name.src
  if [[ ! -s $completion_file || $tool_binary -nt $completion_file || ! -r $binary_record || $(<$binary_record) != $tool_binary ]]; then
    if ! "$@" >|"$completion_file" 2>/dev/null; then
      rm -f "$completion_file" "$binary_record"
      return
    fi
    print -r -- "$tool_binary" >|"$binary_record"
  fi
}
_cache_completion doctl  doctl completion zsh
_cache_completion docker docker completion zsh
_cache_completion gh     gh completion -s zsh
_cache_completion mise   mise completion zsh
_cache_completion helm   helm completion zsh
_cache_completion kind   kind completion zsh
_cache_completion k9s    k9s completion zsh
_cache_completion uv     uv generate-shell-completion zsh

# compinit with a cached dump: full security check at most once a day.
autoload -Uz compinit
_completion_dump_file=$XDG_CACHE_HOME/zsh/zcompdump-$ZSH_VERSION
if [[ -n $_completion_dump_file(#qN.mh+24) || ! -s $_completion_dump_file || $ZDOTDIR/completions -nt $_completion_dump_file ]]; then
  compinit -d "$_completion_dump_file"
else
  compinit -C -d "$_completion_dump_file"
fi

for _deferred_call in $_deferred_compdef_calls; do
  eval "compdef $_deferred_call"
done
unset _deferred_call _deferred_compdef_calls

# Compile the dump in the background so the next start reads it faster.
{
  if [[ ! $_completion_dump_file.zwc -nt $_completion_dump_file ]]; then
    zcompile "$_completion_dump_file"
  fi
} &!
unset _completion_dump_file

zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}
zstyle ':completion:*' menu no                       # fzf-tab draws the menu
zstyle ':completion:*:descriptions' format '[%d]'
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "$XDG_CACHE_HOME/zsh/zcompcache"
zstyle ':completion:*:git-checkout:*' sort false

zstyle ':fzf-tab:*' use-fzf-default-opts yes
# The list is sized to the candidates plus fzf-pad lines (up to 2/3 of the
# screen). Our fzf defaults add a border (2 lines) to the prompt and separator
# lines, so pad 4 shows every candidate of a short list without scrolling.
zstyle ':fzf-tab:*' fzf-pad 4
zstyle ':fzf-tab:*' switch-group '<' '>'
zstyle ':fzf-tab:complete:(cd|z|__zoxide_z):*' fzf-preview 'eza -1 --color=always --icons=auto $realpath 2>/dev/null || ls -1 $realpath'

_load_antidote_bundle plugins.post.txt

ZSH_AUTOSUGGEST_STRATEGY=(history completion)
ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=40
