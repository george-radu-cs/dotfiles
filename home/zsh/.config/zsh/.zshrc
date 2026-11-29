# Interactive zsh. Modules in conf.d/ load in name order, then the OS file,
# then the untracked local.zsh for machine-specific bits and secrets.
#
# Profile startup:  ZPROF=1 zsh -i -c exit
# Time startup:     zbench

if [[ -n $ZPROF ]]; then
  zmodload zsh/zprof
fi

# Greeting only in a top-level terminal, not in tmux panes, nvim or scripts.
if [[ ${DOTFILES_GREETING:-1} == 1 && -z $TMUX && -z $NVIM && $SHLVL -le 1 ]] && (( $+commands[fastfetch] )); then
  fastfetch
fi

mkdir -p "$XDG_CACHE_HOME/zsh/completions" "$XDG_STATE_HOME/zsh" 2>/dev/null

for _config_file in "$ZDOTDIR"/conf.d/*.zsh(N); do
  source "$_config_file"
done
unset _config_file

if [[ $OSTYPE == darwin* ]]; then
  source "$ZDOTDIR/os/darwin.zsh"
else
  source "$ZDOTDIR/os/linux.zsh"
fi

if [[ -r $ZDOTDIR/local.zsh ]]; then
  source "$ZDOTDIR/local.zsh"
fi

if [[ -n $ZPROF ]]; then
  zprof
fi
true
