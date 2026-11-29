# shellcheck shell=bash
# LaTeX: TeX Live comes from the packages step (MacTeX on macOS, distro TeX Live
# on Linux). This makes the rest of the toolchain work:
#   latexindent  needs the Perl modules YAML::Tiny and File::HomeDir
#   Skim         (macOS) jumps back to Neovim on Shift-Cmd-click (SyncTeX)
# latexmk, zathura and vimtex settings come from home/latex and home/nvim.

LATEX_PERL_LIBRARY="$XDG_DATA_HOME/perl5"

setup_latex() {
  _latex_summary="LaTeX"
  if ! command_exists latexmk; then
    print_warning "LaTeX: latexmk not found (the packages step installs TeX Live)"
    _latex_summary="LaTeX not installed"
    return
  fi

  # latexindent (formatter used by texlab/Neovim) needs two pure-Perl modules.
  export PERL5LIB="$LATEX_PERL_LIBRARY/lib/perl5${PERL5LIB:+:$PERL5LIB}"
  if ! perl -MYAML::Tiny -MFile::HomeDir -e 1 2>/dev/null; then
    if is_macos && command_exists cpanm; then
      print_info "LaTeX: installing Perl modules for latexindent into $(path_with_tilde "$LATEX_PERL_LIBRARY")…"
      run cpanm --quiet --notest --local-lib "$LATEX_PERL_LIBRARY" YAML::Tiny File::HomeDir
    else
      print_warning "LaTeX: latexindent needs the Perl modules YAML::Tiny and File::HomeDir (packages step)"
    fi
  fi

  # Skim: reload the PDF when it changes, and Shift-Cmd-click opens the line in Neovim.
  if is_macos && [[ -d /Applications/Skim.app ]]; then
    run defaults write -app Skim SKAutoReloadFileUpdate -bool true
    run defaults write -app Skim SKTeXEditorPreset -string "Custom"
    run defaults write -app Skim SKTeXEditorCommand -string "nvim"
    run defaults write -app Skim SKTeXEditorArguments -string "--headless -c \"VimtexInverseSearch %line '%file'\""
  fi

  if is_macos; then
    _repair_biber_on_apple_silicon
  fi

  local texlive_version pdf_viewer
  texlive_version=$(tex --version 2>/dev/null | sed -n 's/.*(\(TeX Live [0-9]*\).*/\1/p' | head -n 1)
  if is_macos; then
    pdf_viewer=Skim
  else
    pdf_viewer=zathura
  fi
  print_success "LaTeX: ${texlive_version:-TeX Live} · latexmk · biber · latexindent · viewer $pdf_viewer"
  _latex_summary="${texlive_version:-TeX Live}"
}

# MacTeX's biber launcher unpacks its Apple Silicon build with
# `lipo -extract_family`, an option current Xcode versions no longer accept, so
# biber fails ("extracting arm64 binary with lipo failed"). The binary inside is
# fine: extract it with plain `lipo -thin` into ~/.local/bin, which comes before
# /Library/TeX/texbin in PATH. Re-extracted when TeX Live updates biber, and
# removed again once TeX Live's own biber works.
_repair_biber_on_apple_silicon() {
  local texlive_biber=/Library/TeX/texbin/biber extracted_biber="$HOME/.local/bin/biber"
  if [[ ! -x $texlive_biber || $(uname -m) != arm64 ]]; then
    return 0
  fi

  if "$texlive_biber" --version >/dev/null 2>&1; then
    if [[ -f $extracted_biber ]]; then
      run rm -f "$extracted_biber"
      print_info "LaTeX: TeX Live's biber works again, removed the extracted copy"
    fi
    return 0
  fi

  if [[ ! -x $extracted_biber || $texlive_biber -nt $extracted_biber ]]; then
    run mkdir -p "$(dirname "$extracted_biber")"
    run lipo "$texlive_biber" -thin arm64 -output "$extracted_biber" || true
    if [[ $DRY_RUN == 1 ]] || "$extracted_biber" --version >/dev/null 2>&1; then
      print_success "LaTeX: biber extracted to $(path_with_tilde "$extracted_biber") (TeX Live's launcher fails with this Xcode)"
    else
      run rm -f "$extracted_biber"
      print_warning "LaTeX: biber does not work and could not be repaired — bibliographies with biblatex will fail"
    fi
  fi
}
