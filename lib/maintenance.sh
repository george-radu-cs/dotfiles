# shellcheck shell=bash
# shellcheck disable=SC2154  # colour variables come from lib/common.sh
# Keeping an installed machine healthy:
#   doctor   read-only health report (links, packages, toolchains, Neovim, LaTeX…)
#   update   upgrade what the repo manages; pick the steps or run them all
#   prune    list (and with -y remove) what is installed but no longer managed

_mise_binary() {
  command -v mise || echo "$HOME/.local/bin/mise"
}

# On Linux, mise also manages the CLI tools in config.linux.toml.
_use_linux_mise_config() {
  if is_linux; then
    export MISE_ENV=linux
  fi
}

# --- doctor --------------------------------------------------------------------

DOCTOR_PASSED_COUNT=0
DOCTOR_WARNING_COUNT=0
DOCTOR_ERROR_COUNT=0

_doctor_pass() {
  print_success "$*"
  DOCTOR_PASSED_COUNT=$((DOCTOR_PASSED_COUNT + 1))
}

_doctor_warning() {
  print_warning "$*"
  DOCTOR_WARNING_COUNT=$((DOCTOR_WARNING_COUNT + 1))
}

_doctor_error() {
  printf '  %s✗%s %s\n' "$COLOUR_RED" "$COLOUR_RESET" "$*"
  DOCTOR_ERROR_COUNT=$((DOCTOR_ERROR_COUNT + 1))
}

_doctor_heading() {
  printf '\n%s%s%s\n' "$COLOUR_BOLD" "$*" "$COLOUR_RESET"
}

doctor() {
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  _use_linux_mise_config

  _doctor_check_links
  _doctor_check_shell
  _doctor_check_packages
  _doctor_check_toolchains
  _doctor_check_flutter
  _doctor_check_duplicates
  _doctor_check_neovim
  _doctor_check_vscode
  _doctor_check_latex
  _doctor_check_docker
  _doctor_check_theme

  printf '\n%s%d ok · %d warnings · %d errors%s\n' "$COLOUR_BOLD" \
    "$DOCTOR_PASSED_COUNT" "$DOCTOR_WARNING_COUNT" "$DOCTOR_ERROR_COUNT" "$COLOUR_RESET"
  (( DOCTOR_ERROR_COUNT == 0 ))
}

_doctor_check_links() {
  _doctor_heading "Links"
  local unlinked_count
  unlinked_count=$(check_links 2>&1 | grep -c "not linked" || true)
  if (( unlinked_count == 0 )); then
    _doctor_pass "all ${#LINK_PACKAGES[@]} packages linked"
  else
    _doctor_error "$unlinked_count files not linked — run: $DOTFILES_COMMAND link"
  fi
}

_doctor_check_shell() {
  _doctor_heading "Shell"
  if [[ $(basename "${SHELL:-}") == zsh ]]; then
    _doctor_pass "login shell is zsh"
  else
    _doctor_warning "login shell is ${SHELL:-unknown}, not zsh"
  fi

  # Timed by zsh itself: /usr/bin/time isn't installed everywhere (e.g. Debian).
  local startup_milliseconds
  startup_milliseconds=$(zsh -c 'zmodload zsh/datetime; started_at=$EPOCHREALTIME; zsh -i -c exit >/dev/null 2>&1; printf "%.0f" $(( (EPOCHREALTIME - started_at) * 1000 ))' 2>/dev/null || true)
  if (( ${startup_milliseconds:-9999} < 300 )); then
    _doctor_pass "zsh starts in ${startup_milliseconds} ms"
  else
    _doctor_warning "zsh starts in ${startup_milliseconds:-?} ms (profile with: ZPROF=1 zsh -i -c exit)"
  fi
}

_doctor_check_packages() {
  _doctor_heading "Packages"
  if is_macos; then
    local missing_brew_entries
    missing_brew_entries=$(brew bundle check --no-upgrade --verbose --file "$DOTFILES/packages/Brewfile" 2>&1 | grep -c '^→' || true)
    if (( missing_brew_entries == 0 )); then
      _doctor_pass "Brewfile satisfied"
    else
      _doctor_warning "$missing_brew_entries Brewfile entries missing — run: $DOTFILES_COMMAND packages"
    fi

    local outdated_count
    outdated_count=$(brew outdated --quiet 2>/dev/null | wc -l | tr -d ' ')
    if (( outdated_count == 0 )); then
      _doctor_pass "Homebrew packages up to date"
    else
      _doctor_warning "$outdated_count Homebrew packages outdated — run: $DOTFILES_COMMAND update"
    fi
    return
  fi

  local package_list_file="$DOTFILES/packages/$DOTFILES_OS.txt"
  local package_name missing_packages=()
  while IFS= read -r package_name; do
    case $DOTFILES_OS in
      arch)
        if ! pacman -Q "$package_name" >/dev/null 2>&1; then
          missing_packages+=("$package_name")
        fi
        ;;
      fedora)
        if ! rpm -q "$package_name" >/dev/null 2>&1; then
          missing_packages+=("$package_name")
        fi
        ;;
      debian)
        if ! dpkg -s "$package_name" >/dev/null 2>&1; then
          missing_packages+=("$package_name")
        fi
        ;;
    esac
  done < <(read_package_list "$package_list_file")

  if [[ ${#missing_packages[@]} -eq 0 ]]; then
    _doctor_pass "all packages from $(basename "$package_list_file") installed"
  else
    _doctor_warning "${#missing_packages[@]} packages missing: ${missing_packages[*]}"
  fi
}

_doctor_check_toolchains() {
  _doctor_heading "Toolchains"
  local mise_binary
  mise_binary=$(_mise_binary)
  if [[ -x $mise_binary ]]; then
    local missing_tool_count outdated_tool_count
    missing_tool_count=$("$mise_binary" ls 2>/dev/null | grep -c '(missing)' || true)
    outdated_tool_count=$("$mise_binary" outdated 2>/dev/null | tail -n +2 | grep -c . || true)

    if (( missing_tool_count == 0 )); then
      _doctor_pass "mise: all tools installed"
    else
      _doctor_error "mise: $missing_tool_count tools missing — run: $DOTFILES_COMMAND toolchains"
    fi
    if (( outdated_tool_count == 0 )); then
      _doctor_pass "mise: tools up to date"
    else
      _doctor_warning "mise: $outdated_tool_count tools outdated — run: $DOTFILES_COMMAND update"
    fi
  else
    _doctor_error "mise not installed"
  fi

  if command_exists rustup && rustup toolchain list 2>/dev/null | grep -q '^stable'; then
    _doctor_pass "rust $(rustc +stable --version 2>/dev/null | awk '{ print $2 }') (stable)"
  else
    _doctor_error "rust stable missing — run: $DOTFILES_COMMAND toolchains"
  fi
}

# Flutter / Android: quick checks only (the full `flutter doctor` takes 10-20 s).
_doctor_check_flutter() {
  if ! command_exists flutter; then
    return
  fi

  _doctor_heading "Flutter & Android"
  local dart_version
  dart_version=$(dart --version 2>&1 | sed -n 's/.*SDK version: \([^ ]*\).*/\1/p' || true)
  if [[ -n $dart_version ]]; then
    _doctor_pass "Flutter SDK works (Dart $dart_version)"
  else
    _doctor_error "flutter is installed but dart does not run — run: flutter doctor"
  fi

  if [[ -x ${ANDROID_HOME:-/nonexistent}/platform-tools/adb ]]; then
    _doctor_pass "Android SDK at $(path_with_tilde "$ANDROID_HOME")"
  else
    _doctor_warning "Android SDK not found at $(path_with_tilde "${ANDROID_HOME:-\$ANDROID_HOME}") — only needed for Android builds (install it with Android Studio); details: flutter doctor"
  fi
}

# Two installs of the same tool (like Homebrew texlive next to MacTeX) cause
# hard-to-debug problems.
_doctor_check_duplicates() {
  _doctor_heading "Duplicates on PATH"
  local tool_name tool_copies found_duplicates=0
  for tool_name in node npm python3 java go nvim docker pdflatex latexmk; do
    # mise's own copies and the OS's built-in ones (/usr/bin, /bin) don't count.
    tool_copies=$(which -a "$tool_name" 2>/dev/null | grep -v -E '/mise/(shims|installs)/|^/usr/bin/|^/bin/' | awk '!seen[$0]++' || true)
    if (( $(printf '%s' "$tool_copies" | grep -c . || true) > 1 )); then
      _doctor_warning "$tool_name has several copies: $(printf '%s' "$tool_copies" | tr '\n' ' ')"
      found_duplicates=1
    fi
  done

  if (( found_duplicates == 0 )); then
    _doctor_pass "no conflicting copies of key tools"
  fi
}

_doctor_check_neovim() {
  _doctor_heading "Neovim"
  if ! command_exists nvim; then
    _doctor_error "nvim not installed"
    return
  fi

  # Count the warnings plugins report while Neovim starts (and loads VeryLazy).
  local warning_count
  warning_count=$(nvim --headless \
    --cmd "lua _G.startup_warning_count = 0; vim.notify = function(_, level) if (level or 0) >= vim.log.levels.WARN then _G.startup_warning_count = _G.startup_warning_count + 1 end end" \
    "+lua vim.defer_fn(function() vim.api.nvim_exec_autocmds('User', { pattern = 'VeryLazy' }); vim.defer_fn(function() io.stdout:write(_G.startup_warning_count); vim.cmd('qa!') end, 3000) end, 2000)" 2>/dev/null)
  if (( ${warning_count:-1} == 0 )); then
    _doctor_pass "starts without warnings"
  else
    _doctor_warning "${warning_count:-?} warnings at startup — open nvim and check :messages"
  fi

  local broken_tool_count
  broken_tool_count=$(find "$XDG_DATA_HOME/nvim/mason/bin" -type l ! -exec test -e {} \; -print 2>/dev/null | wc -l | tr -d ' ')
  if (( broken_tool_count == 0 )); then
    _doctor_pass "Mason tools intact"
  else
    _doctor_error "$broken_tool_count broken Mason tools — reinstall in :Mason"
  fi
}

_doctor_check_vscode() {
  _doctor_heading "VS Code"
  local vscode_command
  vscode_command=$(_vscode_command)
  if [[ -z $vscode_command ]]; then
    _doctor_warning "VS Code not installed"
    return
  fi

  local user_directory file_name settings_unlinked=0
  user_directory=$(vscode_user_directory)
  for file_name in "${VSCODE_FILES[@]}"; do
    if ! _links_into_repository "$user_directory/$file_name"; then
      settings_unlinked=1
    fi
  done
  if (( settings_unlinked == 0 )); then
    _doctor_pass "settings and keybindings linked"
  else
    _doctor_error "VS Code settings not linked — run: $DOTFILES_COMMAND link"
  fi

  local missing_extension_count
  missing_extension_count=$(comm -23 <(_vscode_wanted_extensions | sort) <("$vscode_command" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' | sort) | grep -c . || true)
  if (( missing_extension_count == 0 )); then
    _doctor_pass "all listed extensions installed"
  else
    _doctor_warning "$missing_extension_count extensions missing — run: $DOTFILES_COMMAND shell"
  fi
}

_doctor_check_latex() {
  _doctor_heading "LaTeX"
  if ! command_exists latexmk; then
    _doctor_warning "TeX Live not installed — run: $DOTFILES_COMMAND packages"
    return
  fi

  if biber --version >/dev/null 2>&1; then
    _doctor_pass "biber works"
  else
    _doctor_error "biber fails — run: $DOTFILES_COMMAND toolchains"
  fi

  if printf '%s\n' '\begin{document}x\end{document}' | latexindent -g /dev/null - >/dev/null 2>&1; then
    _doctor_pass "latexindent works"
  else
    _doctor_error "latexindent fails — run: $DOTFILES_COMMAND toolchains"
  fi
}

_doctor_check_docker() {
  _doctor_heading "Docker"
  if ! command_exists docker; then
    _doctor_error "docker not installed"
    return
  fi

  if docker info >/dev/null 2>&1; then
    _doctor_pass "docker daemon reachable"
  else
    _doctor_warning "docker installed, daemon not running"
  fi
}

# `theme auto`: when it is on, its watcher must be running or nothing switches.
_doctor_check_theme() {
  local auto_settings_file="$XDG_STATE_HOME/dotfiles/theme/auto"
  if [[ ! -f $auto_settings_file ]]; then
    return
  fi

  _doctor_heading "Theme"
  local watcher_running=0
  if is_macos; then
    if launchctl print "gui/$(id -u)/dev.dotfiles.theme-auto" >/dev/null 2>&1; then
      watcher_running=1
    fi
  elif systemctl --user is-active --quiet dotfiles-theme-auto.service 2>/dev/null; then
    watcher_running=1
  fi

  if (( watcher_running == 1 )); then
    _doctor_pass "theme auto: watcher running ($(<"$auto_settings_file"))"
  else
    _doctor_warning "theme auto is on but its watcher is not running — run: theme auto $(<"$auto_settings_file")"
  fi
}

# --- update --------------------------------------------------------------------

# Every update step, in the order they run. `dotctl update <step>…` picks some;
# without names an interactive menu asks (Enter alone runs them all).
# shellcheck disable=SC2034  # read by bootstrap.sh
ALL_UPDATE_STEPS=(system mise rust tldr zsh tmux nvim texlive)

# The steps that apply on this machine, as parallel arrays: name, label, details.
_collect_update_steps() {
  AVAILABLE_UPDATE_STEPS=()
  AVAILABLE_UPDATE_LABELS=()
  AVAILABLE_UPDATE_DESCRIPTIONS=()

  local system_package_manager
  case $DOTFILES_OS in
    macos)  system_package_manager=Homebrew ;;
    arch)   system_package_manager=pacman ;;
    fedora) system_package_manager=dnf ;;
    debian) system_package_manager=apt ;;
  esac

  _add_update_step system  "$system_package_manager" "system packages"
  if is_linux; then
    _add_update_step mise  "mise"          "mise itself and its tools"
  else
    _add_update_step mise  "mise"          "tools (Java, Node, Python, Go, …)"
  fi
  _add_update_step rust    "Rust"          "rustup stable toolchain"
  if command_exists tldr; then
    _add_update_step tldr  "tldr pages"    "offline command examples"
  fi
  _add_update_step zsh     "zsh plugins"   "antidote"
  _add_update_step tmux    "tmux plugins"  "tpm"
  _add_update_step nvim    "Neovim"        "plugins, treesitter parsers, Mason tools"
  if is_macos && command_exists tlmgr; then
    _add_update_step texlive "TeX Live"    "tlmgr (asks for your password)"
  fi
}

_add_update_step() {
  AVAILABLE_UPDATE_STEPS+=("$1")
  AVAILABLE_UPDATE_LABELS+=("$2")
  AVAILABLE_UPDATE_DESCRIPTIONS+=("$3")
}

update_all() {
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  _use_linux_mise_config
  _collect_update_steps

  local chosen_steps=() step_name step_index
  if [[ ${#REQUESTED_UPDATE_STEPS[@]} -gt 0 ]]; then
    for step_name in "${REQUESTED_UPDATE_STEPS[@]}"; do
      if [[ " ${AVAILABLE_UPDATE_STEPS[*]} " != *" $step_name "* ]]; then
        print_warning "$step_name: not available on this machine, skipped"
      fi
    done
    # Keep the usual order, whatever order they were named in.
    local requested_steps=" ${REQUESTED_UPDATE_STEPS[*]} "
    for step_name in "${AVAILABLE_UPDATE_STEPS[@]}"; do
      if [[ $requested_steps == *" $step_name "* ]]; then
        chosen_steps+=("$step_name")
      fi
    done
  elif [[ $ASSUME_YES != 1 && -t 0 && -t 1 ]]; then
    _show_update_menu
    for ((step_index = 0; step_index < ${#AVAILABLE_UPDATE_STEPS[@]}; step_index++)); do
      if [[ ${SELECTED_UPDATE_STEPS[step_index]} == 1 ]]; then
        chosen_steps+=("${AVAILABLE_UPDATE_STEPS[step_index]}")
      fi
    done
  else
    chosen_steps=("${AVAILABLE_UPDATE_STEPS[@]}")
  fi

  if [[ ${#chosen_steps[@]} -eq 0 ]]; then
    print_info "nothing selected, nothing updated"
    return 0
  fi

  UPDATE_RESULTS=()
  for step_name in "${chosen_steps[@]}"; do
    _run_update_step "$step_name"
  done

  print_section "Summary"
  local result_line
  for result_line in "${UPDATE_RESULTS[@]}"; do
    printf '  %s\n' "$result_line"
  done
  if ! git -C "$DOTFILES" diff --quiet -- home/nvim/.config/nvim/lazy-lock.json 2>/dev/null; then
    print_info "lazy-lock.json changed — commit it so other machines get the same plugins (dots)"
  fi
}

_run_update_step() {
  local step_name=$1
  case $step_name in
    system)
      case $DOTFILES_OS in
        macos)  _run_and_record_update "Homebrew" run sh -c 'brew update && brew upgrade' ;;
        arch)   _run_and_record_update "pacman"   run_as_root pacman -Syu --noconfirm ;;
        fedora) _run_and_record_update "dnf"      run_as_root dnf -y upgrade ;;
        debian) _run_and_record_update "apt"      _upgrade_apt_packages ;;
      esac
      ;;
    mise)
      if is_linux && [[ -x $HOME/.local/bin/mise ]]; then
        _run_and_record_update "mise itself" run "$HOME/.local/bin/mise" self-update --yes
      fi
      _run_and_record_update "mise tools" run "$(_mise_binary)" upgrade --yes
      ;;
    rust)    _run_and_record_update "Rust"         run rustup update ;;
    tldr)    _run_and_record_update "tldr pages"   run tldr --update ;;
    zsh)     _run_and_record_update "zsh plugins"  _update_zsh_plugins ;;
    tmux)    _run_and_record_update "tmux plugins" _update_tmux_plugins ;;
    nvim)    _run_and_record_update "Neovim"       _update_neovim ;;
    texlive) _run_and_record_update "TeX Live"     _update_texlive ;;
  esac
}

# Checklist on the terminal, every step ticked: ↑/↓ or j/k move, space ticks,
# a ticks all or none, enter runs the ticked steps, q or esc cancels (none).
# Leaves the choice in SELECTED_UPDATE_STEPS (1 = run).
_show_update_menu() {
  local step_count=${#AVAILABLE_UPDATE_STEPS[@]} cursor_row=0 step_index
  SELECTED_UPDATE_STEPS=()
  for ((step_index = 0; step_index < step_count; step_index++)); do
    SELECTED_UPDATE_STEPS[step_index]=1
  done

  printf '\n%sChoose what to update%s  %s\n' "$COLOUR_BOLD" "$COLOUR_RESET" \
    "$(dimmed '↑↓ move · space select · a all/none · enter update · q cancel')"
  local saved_terminal_settings
  saved_terminal_settings=$(stty -g)
  stty -echo                             # keys pressed between redraws stay off screen
  printf '\e[?25l'                       # hide the cursor while the menu is up
  trap 'stty "$saved_terminal_settings"; printf "\e[?25h"; exit 130' INT
  _draw_update_menu "$cursor_row"

  local pressed_key escape_sequence all_selected
  while :; do
    if ! IFS= read -rsn1 pressed_key; then
      pressed_key=q                      # input closed: cancel
    fi
    if [[ $pressed_key == $'\e' ]]; then  # arrow keys arrive as ESC [ A/B
      if ! IFS= read -rsn2 -t 1 escape_sequence; then
        escape_sequence=""
      fi
      case $escape_sequence in
        '[A') pressed_key=k ;;
        '[B') pressed_key=j ;;
        *)    pressed_key=q ;;
      esac
    fi

    case $pressed_key in
      k)
        cursor_row=$(( (cursor_row + step_count - 1) % step_count ))
        ;;
      j)
        cursor_row=$(( (cursor_row + 1) % step_count ))
        ;;
      ' ')
        SELECTED_UPDATE_STEPS[cursor_row]=$(( 1 - SELECTED_UPDATE_STEPS[cursor_row] ))
        ;;
      a)
        # Everything ticked → untick all; otherwise tick all.
        all_selected=1
        for ((step_index = 0; step_index < step_count; step_index++)); do
          if [[ ${SELECTED_UPDATE_STEPS[step_index]} != 1 ]]; then
            all_selected=0
          fi
        done
        for ((step_index = 0; step_index < step_count; step_index++)); do
          SELECTED_UPDATE_STEPS[step_index]=$(( 1 - all_selected ))
        done
        ;;
      '')
        break
        ;;
      q)
        for ((step_index = 0; step_index < step_count; step_index++)); do
          SELECTED_UPDATE_STEPS[step_index]=0
        done
        break
        ;;
      *)
        continue
        ;;
    esac

    printf '\e[%dA' "$step_count"        # back to the first row and redraw
    _draw_update_menu "$cursor_row"
  done

  stty "$saved_terminal_settings"
  printf '\e[?25h'
  trap - INT
}

_draw_update_menu() {
  local cursor_row=$1 step_index checkbox pointer label
  for ((step_index = 0; step_index < ${#AVAILABLE_UPDATE_STEPS[@]}; step_index++)); do
    if [[ ${SELECTED_UPDATE_STEPS[step_index]} == 1 ]]; then
      checkbox="${COLOUR_GREEN}[x]${COLOUR_RESET}"
    else
      checkbox="[ ]"
    fi

    printf -v label '%-13s' "${AVAILABLE_UPDATE_LABELS[step_index]}"
    if (( step_index == cursor_row )); then
      pointer="${COLOUR_BLUE}❯${COLOUR_RESET}"
      label="${COLOUR_BOLD}${label}${COLOUR_RESET}"
    else
      pointer=" "
    fi

    printf '\e[2K  %s %s %s %s\n' "$pointer" "$checkbox" "$label" "$(dimmed "${AVAILABLE_UPDATE_DESCRIPTIONS[step_index]}")"
  done
}

# Run one update step and record its result for the summary.
_run_and_record_update() {
  local label=$1
  shift
  local started_at=$SECONDS

  print_section "$label"
  if "$@"; then
    UPDATE_RESULTS+=("$(printf '%s✓%s %-14s %s' "$COLOUR_GREEN" "$COLOUR_RESET" "$label" "$(format_duration $((SECONDS - started_at)))")")
  else
    UPDATE_RESULTS+=("$(printf '%s✗%s %-14s failed — see above' "$COLOUR_RED" "$COLOUR_RESET" "$label")")
  fi
}

_upgrade_apt_packages() {
  if ! run_as_root apt-get update -qq; then
    return 1
  fi
  run_as_root apt-get upgrade -y
}

_update_zsh_plugins() {
  local antidote_directory="$XDG_DATA_HOME/antidote"
  if [[ ! -d $antidote_directory ]]; then
    print_warning "antidote not installed"
    return 1
  fi

  run zsh -c "source '$antidote_directory/antidote.zsh' && antidote update"
  # Rebuild the static bundles on the next shell start.
  run rm -f "$XDG_CACHE_HOME/zsh/plugins.zsh" "$XDG_CACHE_HOME/zsh/plugins.post.zsh"
}

_update_tmux_plugins() {
  local plugin_manager_directory="$XDG_DATA_HOME/tmux/plugins/tpm"
  if [[ ! -x $plugin_manager_directory/bin/update_plugins ]]; then
    print_warning "tpm not installed"
    return 1
  fi

  run env TMUX_PLUGIN_MANAGER_PATH="$XDG_DATA_HOME/tmux/plugins/" "$plugin_manager_directory/bin/update_plugins" all
}

# Plugins (and lazy-lock.json), treesitter parsers, Mason tools — in that order,
# because new plugin versions can need newer parsers.
_update_neovim() {
  if ! command_exists nvim; then
    print_warning "nvim not installed"
    return 1
  fi

  print_info "plugins…"
  run nvim --headless "+Lazy! sync" +qa

  print_info "treesitter parsers…"
  run nvim --headless "+lua local loaded, treesitter = pcall(require, 'nvim-treesitter'); if loaded and treesitter.update then treesitter.update():wait(900000) end; vim.cmd('qa!')"

  print_info "Mason tools…"
  run nvim --headless "+lua vim.defer_fn(function()
    require('lazy').load({ plugins = { 'mason.nvim' } })
    local registry = require('mason-registry')
    -- Mason's callbacks run in a fast event context, where Ex commands like
    -- :qa are not allowed; vim.schedule hands each step back to the main loop.
    registry.refresh(vim.schedule_wrap(function()
      local outdated_packages, failed_packages = {}, {}
      for _, mason_package in ipairs(registry.get_installed_packages()) do
        local found_version, latest_version = pcall(mason_package.get_latest_version, mason_package)
        if found_version and latest_version and mason_package:get_installed_version() ~= latest_version then
          table.insert(outdated_packages, mason_package)
        end
      end
      local position = 0
      local function update_next_package()
        position = position + 1
        if position > #outdated_packages then
          if #failed_packages > 0 then
            io.stdout:write('  could not download: ' .. table.concat(failed_packages, ', ') .. ' (Mason registry issue; the installed version is kept)\n')
          end
          vim.cmd('qa!')
          return
        end
        local mason_package = outdated_packages[position]
        mason_package:install({}, vim.schedule_wrap(function(succeeded)
          if succeeded then
            io.stdout:write('  updated ' .. mason_package.name .. '\n')
          else
            table.insert(failed_packages, mason_package.name)
          end
          update_next_package()
        end))
      end
      if #outdated_packages == 0 then
        io.stdout:write('  all Mason tools up to date\n')
      end
      update_next_package()
    end))
  end, 1000)"
}

# TeX Live on macOS (MacTeX) updates through tlmgr, which needs sudo.
_update_texlive() {
  run sudo tlmgr update --self --all
  setup_latex   # re-extract biber if the update replaced it
}

# --- prune ---------------------------------------------------------------------

# List what is installed but not managed by the repo; remove it with -y.
# Never touches App Store apps, taps, or packages other packages depend on.
prune() {
  local remove_items=${ASSUME_YES:-0}
  PRUNE_FOUND_ANY=0

  if is_macos; then
    _prune_homebrew "$remove_items"
  fi
  _prune_vscode_extensions "$remove_items"
  _prune_mise_versions "$remove_items"

  if [[ $PRUNE_FOUND_ANY == 1 && $remove_items != 1 ]]; then
    print_info "nothing removed — run $DOTFILES_COMMAND prune -y to remove the items above"
  fi
}

# Only formulae you installed yourself (leaves) and casks that are in neither
# Brewfile. Dependencies are left to `brew autoremove`; App Store apps and
# taps are never touched (`brew bundle cleanup` would remove those too).
_prune_homebrew() {
  local remove_items=$1
  local brewfile_entries
  brewfile_entries=" $(sed -nE 's/^(brew|cask) "([^"]+)".*/\2/p' "$DOTFILES/packages/Brewfile" "$DOTFILES/packages/Brewfile.extra" | sed 's|.*/||' | tr '\n' ' ') "

  local entry_name unlisted_formulae=()
  while IFS= read -r entry_name; do
    if [[ -n $entry_name && $brewfile_entries != *" ${entry_name##*/} "* ]]; then
      unlisted_formulae+=("$entry_name")
    fi
  done < <(brew leaves --installed-on-request 2>/dev/null)

  local current_cask_name unlisted_casks=()
  while IFS= read -r entry_name; do
    if [[ -z $entry_name || $brewfile_entries == *" $entry_name "* ]]; then
      continue
    fi
    # Renamed casks (e.g. wireshark → wireshark-app) are listed under their new name.
    current_cask_name=$(brew info --cask "$entry_name" 2>/dev/null | sed -n '1s/^==> \([^ ]*\).*/\1/p')
    if [[ -n $current_cask_name && $brewfile_entries == *" $current_cask_name "* ]]; then
      continue
    fi
    unlisted_casks+=("$entry_name")
  done < <(brew list --cask -1 2>/dev/null)

  if [[ ${#unlisted_formulae[@]} -gt 0 ]]; then
    PRUNE_FOUND_ANY=1
    print_info "Homebrew formulae you installed that neither Brewfile lists:"
    print_in_columns "${unlisted_formulae[@]}"
  fi
  if [[ ${#unlisted_casks[@]} -gt 0 ]]; then
    PRUNE_FOUND_ANY=1
    print_info "Homebrew casks that neither Brewfile lists:"
    print_in_columns "${unlisted_casks[@]}"
  fi

  if [[ ${#unlisted_formulae[@]} -eq 0 && ${#unlisted_casks[@]} -eq 0 ]]; then
    print_success "Homebrew: nothing outside the Brewfiles"
  elif [[ $remove_items == 1 ]]; then
    if [[ ${#unlisted_formulae[@]} -gt 0 ]]; then
      run brew uninstall --formula "${unlisted_formulae[@]}"
    fi
    if [[ ${#unlisted_casks[@]} -gt 0 ]]; then
      run brew uninstall --cask "${unlisted_casks[@]}"
    fi
    run brew autoremove   # dependencies nothing needs anymore
  fi
}

_prune_vscode_extensions() {
  local remove_items=$1
  local extension_id extra_extensions=()
  while IFS= read -r extension_id; do
    if [[ -n $extension_id ]]; then
      extra_extensions+=("$extension_id")
    fi
  done < <(vscode_extra_extensions)

  if [[ ${#extra_extensions[@]} -eq 0 ]]; then
    print_success "VS Code: no extensions outside the list"
    return
  fi

  PRUNE_FOUND_ANY=1
  print_info "VS Code extensions not in vscode/extensions.txt:"
  print_in_columns "${extra_extensions[@]}"
  if [[ $remove_items == 1 ]]; then
    local vscode_command
    vscode_command=$(_vscode_command)
    for extension_id in "${extra_extensions[@]}"; do
      if ! run "$vscode_command" --uninstall-extension "$extension_id" >/dev/null 2>&1; then
        print_warning "could not remove $extension_id"
      fi
    done
  fi
}

_prune_mise_versions() {
  local remove_items=$1
  local mise_binary
  mise_binary=$(_mise_binary)
  _use_linux_mise_config

  local tool_version unused_versions=()
  while IFS= read -r tool_version; do
    if [[ -n $tool_version ]]; then
      unused_versions+=("$tool_version")
    fi
  done < <("$mise_binary" prune --dry-run 2>&1 | grep -o 'mise [^ ]* is prunable' | awk '{ print $2 }' | sort -u || true)

  if [[ ${#unused_versions[@]} -eq 0 ]]; then
    print_success "mise: no unused tool versions"
    return
  fi

  PRUNE_FOUND_ANY=1
  print_info "mise tool versions no config uses:"
  print_in_columns "${unused_versions[@]}"
  if [[ $remove_items == 1 ]]; then
    run "$mise_binary" prune --yes
  fi
}
