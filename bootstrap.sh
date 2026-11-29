#!/usr/bin/env bash
# shellcheck disable=SC2154  # colour variables come from lib/common.sh
# Set up a machine from this repo. `./bootstrap.sh` (or `dotctl` once linked) shows help; `install`
# runs packages → links → toolchains → docker → fonts → shell. Safe to re-run.
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DOTFILES

for library_name in common link packages toolchains latex docker fonts shell kde vscode maintenance tidy; do
  # shellcheck source=/dev/null
  source "$DOTFILES/lib/$library_name.sh"
done

usage() {
  cat <<EOF
${COLOUR_BOLD}Usage:${COLOUR_RESET} $DOTFILES_COMMAND <command> [options]

Set up this machine from the repo. Running without a command shows this help.

${COLOUR_BOLD}Setup:${COLOUR_RESET}
  install        run every step below, in order (new machine, or to re-sync)
  packages       system packages: Brewfile / pacman / dnf / apt, and mise
  link           symlink home/* into \$HOME and VS Code's settings (files in the way are backed up)
  toolchains     mise tools (Java, Node, Bun, Python, uv, IPython, …), Rust, LaTeX
  docker         Docker Engine (Linux) / check Docker Desktop (macOS)
  fonts          JetBrainsMono Nerd Font
  shell          login shell, zsh/tmux/Neovim plugins, VS Code extensions, theme
  kde            Linux: KDE Plasma settings saved in kde/ (see kde-save)
                 Steps can be combined: $DOTFILES_COMMAND link shell

${COLOUR_BOLD}Maintenance:${COLOUR_RESET}
  doctor         health report: links, packages, toolchains, Neovim, LaTeX, Docker
  update [STEP…] upgrade packages, mise, Rust, zsh/tmux/Neovim plugins (asks which)
  prune          list what is installed but no longer managed (-y removes it)
  tidy [CHECK…]  free disk space: pick checks, see a report, choose per folder
  kde-save       Linux: save this machine's KDE Plasma settings into kde/

${COLOUR_BOLD}Backups:${COLOUR_RESET}
  backup         copy the current config and shell history, change nothing
  clean          move leftovers of an old setup (zinit, p10k, …) into a backup
  backups        list backups
  restore [NAME] undo the newest backup, or the one named NAME
  check          report missing or broken links
  unlink         remove every link this repo created

${COLOUR_BOLD}Options:${COLOUR_RESET}
  -n, --dry-run  print what would happen, change nothing
      --extra    with packages/install on macOS: also install Brewfile.extra
      --report   with tidy: only show what takes space
  -y, --yes      with prune: remove the listed items; with update: no menu, update all
  -h, --help     show this help; with a command, help for that command

${COLOUR_BOLD}Examples:${COLOUR_RESET}
  $DOTFILES_COMMAND install -n      preview a full install
  $DOTFILES_COMMAND backup          snapshot first
  $DOTFILES_COMMAND install         set everything up
  $DOTFILES_COMMAND link            re-link after adding a config
  $DOTFILES_COMMAND doctor          check that everything is healthy
  $DOTFILES_COMMAND update          choose what to upgrade (enter: everything)
  $DOTFILES_COMMAND update nvim zsh only those steps
  $DOTFILES_COMMAND tidy            see what takes disk space, pick what to remove
  $DOTFILES_COMMAND restore         undo the last change
  $DOTFILES_COMMAND help restore    details for one command
EOF
}

ALL_STEPS=(packages link toolchains docker fonts shell kde)
COMMANDS=(install "${ALL_STEPS[@]}" doctor update prune tidy kde-save backup clean backups restore check unlink help)

# Closest command name (edit distance ≤ 2, or a prefix), for "did you mean".
# Other candidates can follow the word: suggest <word> [candidate…]
suggest() {
  local typed_word=$1
  shift
  if [[ $# -eq 0 ]]; then
    set -- "${COMMANDS[@]}"
  fi

  printf '%s\n' "$@" | awk -v typed_word="$typed_word" '
    # Levenshtein distance: the fewest single-character edits from one word to the other.
    function edit_distance(first, second,   row, column, first_length, second_length, distance, substitution_cost) {
      first_length = length(first); second_length = length(second)
      for (row = 0; row <= first_length; row++) distance[row, 0] = row
      for (column = 0; column <= second_length; column++) distance[0, column] = column
      for (row = 1; row <= first_length; row++) {
        for (column = 1; column <= second_length; column++) {
          substitution_cost = substr(first, row, 1) != substr(second, column, 1)
          distance[row, column] = distance[row - 1, column] + 1
          if (distance[row, column - 1] + 1 < distance[row, column]) {
            distance[row, column] = distance[row, column - 1] + 1
          }
          if (distance[row - 1, column - 1] + substitution_cost < distance[row, column]) {
            distance[row, column] = distance[row - 1, column - 1] + substitution_cost
          }
        }
      }
      return distance[first_length, second_length]
    }
    {
      candidate_distance = edit_distance(typed_word, $0)
      if (best_candidate == "" || candidate_distance < best_distance) {
        best_candidate = $0
        best_distance = candidate_distance
      }
    }
    END {
      if (best_distance <= 2 || index(best_candidate, typed_word) == 1) print best_candidate
    }'
}

# Detailed help for one command: dotctl help <command> or <command> --help
command_help() {
  local command_name=$1 help_text
  case $command_name in
    install) help_text="Run every setup step in order: packages, link, toolchains, docker, fonts, shell.
Use it on a new machine, or again later to bring a machine back in line with the
repo. Steps that have nothing to do finish immediately.

  $DOTFILES_COMMAND install -n        preview, change nothing
  $DOTFILES_COMMAND install --extra   also install packages/Brewfile.extra (macOS)" ;;
    packages) help_text="Install system packages. Installed packages are never upgraded.

  macOS   Xcode Command Line Tools, Homebrew, packages/Brewfile
          (--extra adds packages/Brewfile.extra)
  Linux   packages/arch.txt, fedora.txt or debian.txt, the WezTerm repository,
          and mise" ;;
    link) help_text="Symlink every package in home/ into \$HOME with GNU Stow.

Anything already in the way is moved to ~/.dotfiles-backup/<date>/ (undo with
'restore'). An existing ~/.gitconfig is also copied to the untracked
~/.config/git/config.local so machine-specific git settings survive." ;;
    toolchains) help_text="Install language toolchains, only what is missing.

  mise     languages in ~/.config/mise/config.toml (Java, Node, Python, Go,
           Flutter, …) on every OS; on Linux also the CLI tools in
           config.linux.toml (Neovim, fzf, lazygit, …)
  rustup   official installer, stable toolchain, clippy, rustfmt, rust-analyzer
  LaTeX    Perl modules for latexindent; on macOS, Skim set up to jump back to
           Neovim and a working biber on Apple Silicon (TeX Live itself comes
           from the packages step)" ;;
    docker) help_text="  macOS   checks that Docker Desktop is installed (it comes from the Brewfile)
  Linux   adds Docker's repository (Fedora, Debian), installs the engine with
          Compose and Buildx, writes /etc/docker/daemon.json, enables the
          service and adds you to the docker group (log out and in afterwards)" ;;
    fonts) help_text="  macOS   nothing to do: the Brewfile installs JetBrainsMono Nerd Font
  Linux   downloads a pinned JetBrainsMono Nerd Font release into
          ~/.local/share/fonts and refreshes the font cache" ;;
    shell) help_text="Finish the shell setup: make zsh the login shell, carry ~/.zsh_history over
to ~/.local/state/zsh/history, install antidote and the tmux plugins, restore
Neovim plugins from lazy-lock.json, and apply the default theme if none is set." ;;
    backup) help_text="Copy everything this repo manages (plus shell history) to
~/.dotfiles-backup/<date>/. Nothing is changed. Linked files are stored with
their real contents. Bring a snapshot back with: $DOTFILES_COMMAND restore <name>" ;;
    clean) help_text="Move leftovers of an old setup (zinit, ~/.tmux, p10k caches, .zcompdump files,
nvim.bak, neofetch config) into ~/.dotfiles-backup/<date>/. Undo with 'restore'." ;;
    backups) help_text="List the backups in ~/.dotfiles-backup that 'restore' can bring back." ;;
    restore) help_text="Undo the newest backup, or the one named: $DOTFILES_COMMAND restore <name>

Removes this repo's links, deletes files the bootstrap created, and moves the
backed-up files back. Whatever is in the way is backed up first, so a restore
can itself be undone. List backups with: $DOTFILES_COMMAND backups" ;;
    doctor) help_text="Read-only health report, with a fix for every problem it finds:
links, login shell and zsh startup time, missing or outdated packages and mise
tools, Rust, several copies of the same tool on PATH, Neovim startup warnings
and broken Mason tools, LaTeX (biber, latexindent) and Docker.
Exits with 1 when something is broken." ;;
    update) help_text="Upgrade what the repo manages. In a terminal it first shows a checklist with
every step selected: space toggles one, a selects all or none, enter starts
(so enter alone updates everything), q cancels.
  system     Homebrew (macOS) or pacman / dnf / apt (Linux)
  mise       all tools, and mise itself on Linux
  rust       Rust stable (rustup)
  tldr       tldr pages
  zsh        zsh plugins (antidote)
  tmux       tmux plugins (tpm)
  nvim       Neovim: lazy.nvim plugins, then treesitter parsers, then Mason tools
  texlive    TeX Live through tlmgr on macOS (asks for your password)

  $DOTFILES_COMMAND update             choose in the checklist
  $DOTFILES_COMMAND update nvim zsh    only these steps, no checklist
  $DOTFILES_COMMAND update -y          everything, no checklist (also when not in a terminal)
Commit lazy-lock.json afterwards so every machine uses the same plugins." ;;
    tidy) help_text="Free disk space in four steps:
  1. pick what to look at (a checklist that remembers your last choice), or
     name the checks:  $DOTFILES_COMMAND tidy jetbrains docker go
  2. a report: what each check found and how much space it takes
  3. one checklist per check, split per folder where it makes sense (each
     project's node_modules, each JetBrains IDE version, each emulator, …)
  4. one confirmation, then everything chosen is removed

Checks: projects go node bun python java rust mise homebrew jetbrains vscode
neovim texlive flutter android xcode docker logs backups system (only those
this machine has are offered). Items are marked safe, rebuild or careful;
safe ones and build output of projects untouched for 30+ days start ticked,
careful ones never. Tools' own cleanup commands are used where they exist.

  $DOTFILES_COMMAND tidy --report            only the report, with every item
  $DOTFILES_COMMAND tidy -n                  choose, then show what would run
  $DOTFILES_COMMAND tidy -y                  every check, remove what starts ticked, no questions
  $DOTFILES_COMMAND tidy --older-than 60     'old' projects: untouched 60+ days
  $DOTFILES_COMMAND tidy --path ~/Work       search this folder for projects (repeatable)
  $DOTFILES_COMMAND tidy --report --big-files  also list files over 1 GB in ~" ;;
    prune) help_text="List what is installed but no longer managed by the repo:
Homebrew packages in neither Brewfile (macOS) and mise tool versions no config
uses. Nothing is removed unless you add -y:  $DOTFILES_COMMAND prune -y" ;;
    kde) help_text="Linux with KDE Plasma: copy the settings saved in kde/ back into ~/.config
(shortcuts, window manager, keyboard and mouse, theme and fonts, panels).
Files that differ are backed up first (undo with 'restore'). Log out and back
in afterwards. Does nothing on macOS or before anything was saved." ;;
    kde-save) help_text="Linux with KDE Plasma: copy this machine's Plasma settings into kde/ so the
'kde' step can apply them on other machines. The files are copied, not linked,
because Plasma replaces its config files when it saves. Review the result and
commit it with 'dots'." ;;
    check) help_text="Report every file from home/ that is not linked into \$HOME, or links elsewhere.
Exits with 1 if something is missing." ;;
    unlink) help_text="Remove every symlink this repo created. Backups are not touched; use 'restore'
to bring old files back." ;;
    help) help_text="Show the overview, or detailed help for one command: $DOTFILES_COMMAND help <command>" ;;
    *) usage_error "unknown command '$command_name'" "$(suggest "$command_name")" ;;
  esac

  printf '%s%s %s%s\n\n%s\n' "$COLOUR_BOLD" "$DOTFILES_COMMAND" "$command_name" "$COLOUR_RESET" "$help_text"
}

# Wrong command or option: short message on stderr, exit 2 (usage error).
usage_error() {
  local message=$1 suggestion=${2:-}
  printf '%s✗ %s%s\n' "$COLOUR_RED" "$message" "$COLOUR_RESET" >&2
  if [[ -n $suggestion ]]; then
    printf "  Did you mean '%s'?\n" "$suggestion" >&2
  fi
  printf '  Run %s --help to see all commands.\n' "$DOTFILES_COMMAND" >&2
  exit 2
}

# --- command line --------------------------------------------------------------

STEPS=()
MODE=""
FIRST_COMMAND=""            # for `<command> --help`
WANT_HELP=0
REQUESTED_UPDATE_STEPS=()   # update: the steps named on the command line
while [[ $# -gt 0 ]]; do
  # After `tidy`, words are check names, even those that are also commands
  # (docker, backups): `dotctl tidy docker` must not start the docker step.
  if [[ $FIRST_COMMAND == tidy && $1 != -* ]]; then
    if [[ " ${TIDY_CHECK_IDS[*]} " != *" $1 "* ]]; then
      usage_error "unknown tidy check '$1' (checks: ${TIDY_CHECK_IDS[*]})" "$(suggest "$1" "${TIDY_CHECK_IDS[@]}")"
    fi
    TIDY_REQUESTED_CHECKS+=("$1")
    shift
    continue
  fi

  case $1 in
    install|packages|link|toolchains|docker|fonts|shell|kde|kde-save|doctor|update|prune|tidy|check|unlink|clean|backup|backups|restore)
      if [[ -z $FIRST_COMMAND ]]; then
        FIRST_COMMAND=$1
      fi
      ;;
  esac

  case $1 in
    install)                     MODE="install" ;;
    packages|link|toolchains|docker|fonts|shell|kde)
                                 MODE=install
                                 STEPS+=("$1") ;;
    doctor)                      MODE="doctor" ;;
    update)                      MODE="update" ;;
    prune)                       MODE="prune" ;;
    tidy)                        MODE="tidy" ;;
    --report)                    TIDY_REPORT_ONLY=1 ;;
    --big-files)                 TIDY_BIG_FILES=1 ;;
    --older-than)
      if [[ ! ${2:-} =~ ^[0-9]+$ ]]; then
        usage_error "--older-than needs a number of days, e.g. --older-than 60"
      fi
      TIDY_OLDER_THAN_DAYS=$2
      shift
      ;;
    --path)
      if [[ ! -d ${2:-} ]]; then
        usage_error "--path needs an existing folder"
      fi
      TIDY_SEARCH_PATHS+=("$(cd "$2" && pwd)")
      shift
      ;;
    kde-save)                    MODE="kde-save" ;;
    check|--check)               MODE="check" ;;
    unlink|--unlink)             MODE="unlink" ;;
    clean|--clean)               MODE="clean" ;;
    backup|--backup)             MODE="backup" ;;
    backups|--backups)           MODE="backups" ;;
    restore|--restore)
      MODE="restore"
      if [[ ${2:-} && $2 != -* ]]; then
        RESTORE_FROM=$2
        shift
      fi
      ;;
    -n|--dry-run)                DRY_RUN=1 ;;
    -y|--yes)                    ASSUME_YES=1 ;;   # prune: actually remove
    --extra)                     WITH_EXTRA=1 ;;
    -h|--help)                   WANT_HELP=1 ;;
    help)
      if [[ -n ${2:-} && $2 != -* ]]; then
        command_help "$2"
      else
        usage
      fi
      exit 0
      ;;
    -*)
      usage_error "unknown option '$1'"
      ;;
    *)
      if [[ $FIRST_COMMAND == update ]]; then
        if [[ " ${ALL_UPDATE_STEPS[*]} " != *" $1 "* ]]; then
          usage_error "unknown update step '$1'" "$(suggest "$1" "${ALL_UPDATE_STEPS[@]}")"
        fi
        REQUESTED_UPDATE_STEPS+=("$1")
      else
        usage_error "unknown command '$1'" "$(suggest "$1")"
      fi
      ;;
  esac
  shift
done

if [[ $WANT_HELP == 1 ]]; then
  if [[ -n $FIRST_COMMAND ]]; then
    command_help "$FIRST_COMMAND"
  else
    usage
  fi
  exit 0
fi
if [[ -z $MODE ]]; then
  usage
  exit 0
fi
export DRY_RUN ASSUME_YES WITH_EXTRA TIDY_REPORT_ONLY TIDY_BIG_FILES TIDY_OLDER_THAN_DAYS

# --- run -----------------------------------------------------------------------

detect_operating_system
dry_run_notice=""
if [[ $DRY_RUN == 1 ]]; then
  dry_run_notice=$(printf '  %s(dry run: nothing will change)%s' "$COLOUR_YELLOW" "$COLOUR_RESET")
fi
printf '%sdotfiles%s · %s · %s%s\n' "$COLOUR_BOLD" "$COLOUR_RESET" "$(operating_system_name)" "$(path_with_tilde "$DOTFILES")" "$dry_run_notice"

case $MODE in
  doctor)
    doctor
    exit $?
    ;;
  update)
    update_all
    exit 0
    ;;
  prune)
    prune
    exit 0
    ;;
  tidy)
    tidy
    exit 0
    ;;
  kde-save)
    kde_save
    exit 0
    ;;
  check)
    check_links
    exit $?
    ;;
  unlink)
    unlink_all
    exit 0
    ;;
  backup)
    backup_config
    exit 0
    ;;
  clean)
    clean_legacy
    print_info "backups: $(path_with_tilde "$BACKUP_DIRECTORY")"
    exit 0
    ;;
  backups)
    backup_folders=$(_list_backups | sort)
    if [[ -z $backup_folders ]]; then
      print_info "no backups in ~/.dotfiles-backup"
    else
      while read -r backup_folder; do
        print_info "$(basename "$backup_folder")"
      done <<<"$backup_folders"
    fi
    exit 0
    ;;
  restore)
    restore_backup "${RESTORE_FROM:-}"
    exit 0
    ;;
esac

# install (all steps, or the ones named)
if [[ ${#STEPS[@]} -eq 0 ]]; then
  STEPS=("${ALL_STEPS[@]}")
fi

# Only the packages and docker steps need root; ask for the password once, up front.
if [[ $DRY_RUN != 1 && $EUID -ne 0 ]] && is_linux && [[ " ${STEPS[*]} " == *" packages "* || " ${STEPS[*]} " == *" docker "* ]]; then
  if ! sudo -v; then
    exit_with_error "sudo is required for system packages"
  fi
fi

total_steps=${#STEPS[@]}
step_number=0
install_started_at=$SECONDS
STEP_RESULTS=()

step_plan=""
for step_name in "${STEPS[@]}"; do
  step_plan+="${step_plan:+ → }$step_name"
done
printf '%s%s%s\n' "$COLOUR_DIM" "$step_plan" "$COLOUR_RESET"

for step_name in "${STEPS[@]}"; do
  step_number=$((step_number + 1))
  step_started_at=$SECONDS
  STEP_SUMMARY=""

  case $step_name in
    packages)
      print_stage_header $step_number "$total_steps" "Packages"
      install_packages
      ;;
    link)
      print_stage_header $step_number "$total_steps" "Links"
      link_all
      link_vscode
      ;;
    toolchains)
      print_stage_header $step_number "$total_steps" "Toolchains"
      install_toolchains
      ;;
    docker)
      print_stage_header $step_number "$total_steps" "Docker"
      install_docker
      ;;
    fonts)
      print_stage_header $step_number "$total_steps" "Fonts"
      install_fonts
      ;;
    shell)
      print_stage_header $step_number "$total_steps" "Shell"
      setup_shell
      setup_tmux
      setup_tldr
      setup_nvim
      install_vscode_extensions
      setup_theme
      ;;
    kde)
      print_stage_header $step_number "$total_steps" "KDE"
      kde_apply
      ;;
  esac

  step_duration=$(format_duration $((SECONDS - step_started_at)))
  printf '  %sdone in %s%s\n' "$COLOUR_DIM" "$step_duration" "$COLOUR_RESET"
  STEP_RESULTS+=("$(printf '%-11s%s%7s%s  %s' "$step_name" "$COLOUR_DIM" "$step_duration" "$COLOUR_RESET" "$STEP_SUMMARY")")
done

if (( total_steps == ${#ALL_STEPS[@]} )); then
  finished_label="All $total_steps steps"
elif (( total_steps == 1 )); then
  finished_label="1 step"
else
  finished_label="$total_steps steps"
fi
printf '\n%s✓ %s finished in %s%s\n' "$COLOUR_GREEN$COLOUR_BOLD" "$finished_label" "$(format_duration $((SECONDS - install_started_at)))" "$COLOUR_RESET"
for step_result in "${STEP_RESULTS[@]}"; do
  printf '  %s\n' "$step_result"
done

if [[ -n ${BACKUP_DIRECTORY:-} && -f $BACKUP_DIRECTORY/.manifest ]]; then
  print_info "replaced files are in $(path_with_tilde "$BACKUP_DIRECTORY")  (undo: $DOTFILES_COMMAND restore)"
fi
if [[ $DRY_RUN != 1 ]]; then
  printf '\n  next: %sexec zsh%s  (or open a new terminal)\n' "$COLOUR_BOLD" "$COLOUR_RESET"
fi
