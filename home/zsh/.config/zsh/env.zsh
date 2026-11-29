# Environment and PATH for every zsh. Sourced from ~/.zshenv and again from
# .zprofile, because macOS's /etc/zprofile (path_helper) reorders PATH for
# login shells. `typeset -U` keeps entries unique, so re-sourcing is harmless.

typeset -gU path fpath manpath

# --- Homebrew (static equivalent of `brew shellenv`, no subprocess) ----------
for _homebrew_prefix in /opt/homebrew /home/linuxbrew/.linuxbrew /usr/local; do
  if [[ -x $_homebrew_prefix/bin/brew ]]; then
    export HOMEBREW_PREFIX=$_homebrew_prefix
    export HOMEBREW_CELLAR=$_homebrew_prefix/Cellar
    if [[ $_homebrew_prefix == /opt/homebrew ]]; then
      export HOMEBREW_REPOSITORY=$_homebrew_prefix
    else
      export HOMEBREW_REPOSITORY=$_homebrew_prefix/Homebrew
    fi
    path=($_homebrew_prefix/bin $_homebrew_prefix/sbin $path)
    fpath=($_homebrew_prefix/share/zsh/site-functions $fpath)
    manpath=($_homebrew_prefix/share/man $manpath '')
    export INFOPATH="$_homebrew_prefix/share/info${INFOPATH:+:$INFOPATH}"
    break
  fi
done
unset _homebrew_prefix
export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_ENV_HINTS=1

# --- language / SDK homes ------------------------------------------------------
export GOPATH="$HOME/go"
if [[ $OSTYPE == darwin* ]]; then
  export ANDROID_HOME="$HOME/Library/Android/sdk"
else
  export ANDROID_HOME="$HOME/Android/Sdk"
  export MISE_ENV=linux   # also loads ~/.config/mise/config.linux.toml (CLI tools)
fi

# --- PATH: personal bins first, then anything that exists ----------------------
# (N-/) keeps only directories that actually exist on this machine.
path=(
  $HOME/.local/bin
  $XDG_DATA_HOME/mise/shims       # non-interactive shells; .zshrc activates mise properly
  $HOME/.cargo/bin
  $path
  /Library/TeX/texbin(N-/)            # MacTeX
  $GOPATH/bin(N-/)
  $HOME/.bun/bin(N-/)
  $HOME/.pub-cache/bin(N-/)
  $HOME/.ghcup/bin(N-/)
  $ANDROID_HOME/emulator(N-/)
  $ANDROID_HOME/platform-tools(N-/)
  $ANDROID_HOME/cmdline-tools/latest/bin(N-/)
  "$HOME/Library/Application Support/JetBrains/Toolbox/scripts"(N-/)
  $XDG_DATA_HOME/JetBrains/Toolbox/scripts(N-/)
)

# Perl modules installed for latexindent (lib/latex.sh)
if [[ -d $XDG_DATA_HOME/perl5/lib/perl5 ]]; then
  export PERL5LIB="$XDG_DATA_HOME/perl5/lib/perl5${PERL5LIB:+:$PERL5LIB}"
fi

# --- defaults ------------------------------------------------------------------
export LANG="${LANG:-en_US.UTF-8}"
if [[ -n $SSH_CONNECTION ]] || (( ! $+commands[nvim] )); then
  export EDITOR=vim
else
  export EDITOR=nvim
fi
export VISUAL=$EDITOR
export PAGER=less
export LESS='-R --mouse'
export LESSHISTFILE="$XDG_STATE_HOME/less/history"
