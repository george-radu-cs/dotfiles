# shellcheck shell=bash
# Language toolchains.
#   mise   → languages (config.toml, every OS) and, on Linux, CLI tools (config.linux.toml)
#   rustup → rust stable + cargo, clippy, rustfmt, rust-analyzer (official
#            installer from rust-lang.org on every OS; updates: rustup update)
#   C/C++, Lua → system packages step

install_toolchains() {
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  _install_mise_tools
  _install_rust
  setup_latex
  # shellcheck disable=SC2154  # set by setup_latex (lib/latex.sh)
  set_step_summary "$_mise_summary · rust $_rust_version · $_latex_summary"
}

# mise: install only when something is missing; otherwise one summary line.
_install_mise_tools() {
  _mise_summary="mise tools"
  if ! command_exists mise && [[ ! -x $HOME/.local/bin/mise ]]; then
    # In a dry run the packages step only printed its install, so mise may not exist yet.
    if [[ $DRY_RUN != 1 ]]; then
      exit_with_error "mise missing (run the packages step first)"
    fi
    run mise install --yes
    return
  fi

  if is_linux; then
    export MISE_ENV=linux
  fi
  local mise_binary missing_tools
  mise_binary=$(command -v mise || echo "$HOME/.local/bin/mise")
  "$mise_binary" trust --yes --all >/dev/null 2>&1 || true
  missing_tools=$("$mise_binary" ls 2>/dev/null | awk '/\(missing\)/ { print $1 }' | sort -u | tr '\n' ' ')

  if [[ -n $missing_tools ]]; then
    print_info "mise: installing ${missing_tools% }  (first run downloads several JDKs)…"
    run "$mise_binary" install --yes
  fi

  # "java ×5 · node 26.13.1 · bun 1.4.5 · …" from `mise ls`
  local summary
  summary=$("$mise_binary" ls 2>/dev/null | awk '
    !/\(missing\)/ {
      version_count[$1]++
      if (!($1 in first_version)) {
        first_version[$1] = $2
        tools_in_order[++tool_count] = $1
      }
    }
    END {
      for (position = 1; position <= tool_count; position++) {
        tool = tools_in_order[position]
        shown_version = version_count[tool] > 1 ? "×" version_count[tool] : first_version[tool]
        line = line (position > 1 ? " · " : "") tool " " shown_version
      }
      print line
    }')
  print_success "mise: ${summary:-no tools}"
  _mise_summary="${summary:-mise}"
}

# rustup: install/repair only when stable or a component is missing.
_install_rust() {
  _rust_version="stable"
  local wanted_components=(rust-analyzer clippy rustfmt)

  if command_exists rustup && rustup toolchain list 2>/dev/null | grep -q '^stable'; then
    local installed_components missing_components=() component
    installed_components=$(rustup component list --installed --toolchain stable 2>/dev/null)
    for component in "${wanted_components[@]}"; do
      if ! grep -q "^$component" <<<"$installed_components"; then
        missing_components+=("$component")
      fi
    done
    if [[ ${#missing_components[@]} -gt 0 ]]; then
      print_info "rust: adding ${missing_components[*]}…"
      run rustup component add --toolchain stable "${missing_components[@]}"
    fi
  else
    if ! command_exists rustup; then
      print_info "rust: installing rustup (official installer from rust-lang.org)…"
      if [[ $DRY_RUN == 1 ]]; then
        run sh -c 'curl https://sh.rustup.rs | sh -s -- -y --no-modify-path'
      else
        curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile default
      fi
    fi
    run rustup toolchain install stable --profile default
    run rustup component add --toolchain stable "${wanted_components[@]}"
  fi

  if command_exists rustc; then
    _rust_version=$(rustc +stable --version 2>/dev/null | awk '{ print $2 }')
  fi
  print_success "rust ${_rust_version} (stable) · ${wanted_components[*]}   $(dimmed "update with: rustup update")"
}
