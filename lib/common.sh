# shellcheck shell=bash
# Shared helpers for bootstrap and its step scripts. Sourced, never executed.

DOTFILES="${DOTFILES:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# How the user ran us, for help text and hints: dotctl (the wrapper) or ./bootstrap.sh.
DOTFILES_COMMAND="${DOTFILES_COMMAND:-./bootstrap.sh}"
DRY_RUN="${DRY_RUN:-0}"
ASSUME_YES="${ASSUME_YES:-0}"

export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"

# Colours only in a real terminal; NO_COLOR (https://no-color.org) turns them off.
if [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-} != dumb ]]; then
  COLOUR_RESET=$'\e[0m'
  COLOUR_BOLD=$'\e[1m'
  COLOUR_DIM=$'\e[2m'
  COLOUR_BLUE=$'\e[34m'
  COLOUR_GREEN=$'\e[32m'
  COLOUR_YELLOW=$'\e[33m'
  COLOUR_RED=$'\e[31m'
else
  COLOUR_RESET=''
  COLOUR_BOLD=''
  COLOUR_DIM=''
  COLOUR_BLUE=''
  COLOUR_GREEN=''
  COLOUR_YELLOW=''
  COLOUR_RED=''
fi

# --- output --------------------------------------------------------------------

# "==> Homebrew" heading inside a step.
print_section() {
  printf '\n%s==>%s %s%s%s\n' "$COLOUR_BLUE" "$COLOUR_RESET" "$COLOUR_BOLD" "$*" "$COLOUR_RESET"
}

# Section header for a step:  "[2/6] Links ─────────────────────────"
print_stage_header() {
  local current_step=$1 total_steps=$2 label=$3
  local header_text="[$current_step/$total_steps] $label "

  local line_width
  line_width=$(tput cols 2>/dev/null || echo 72)
  if (( line_width > 72 )); then
    line_width=72
  fi

  local rule="" position
  for ((position = ${#header_text}; position < line_width; position++)); do
    rule+="─"
  done

  printf '\n%s%s%s%s%s\n' "$COLOUR_BOLD" "$header_text" "$COLOUR_DIM" "$rule" "$COLOUR_RESET"
}

# Dimmed text for inline tips, e.g. print_success "done   $(dimmed "undo with …")"
dimmed() {
  printf '%s%s%s' "$COLOUR_DIM" "$*" "$COLOUR_RESET"
}

# One-line result of the current step, shown again in the final summary.
# shellcheck disable=SC2034  # read by bootstrap.sh
set_step_summary() {
  STEP_SUMMARY=$*
}

# Print names in columns that fit the terminal (dimmed, indented).
print_in_columns() {
  local terminal_width
  terminal_width=$(tput cols 2>/dev/null || echo 100)

  local line="    " name
  for name in "$@"; do
    if (( ${#line} + ${#name} + 2 > terminal_width )); then
      printf '%s%s%s\n' "$COLOUR_DIM" "$line" "$COLOUR_RESET"
      line="    "
    fi
    line+="$name  "
  done

  if [[ $line != "    " ]]; then
    printf '%s%s%s\n' "$COLOUR_DIM" "$line" "$COLOUR_RESET"
  fi
}

# "macOS 26.6 (arm64)" / "Fedora Linux 43 (KDE Plasma Desktop Edition)"
operating_system_name() {
  if [[ $DOTFILES_OS == macos ]]; then
    printf 'macOS %s (%s)' "$(sw_vers -productVersion 2>/dev/null)" "$(uname -m)"
  else
    # shellcheck disable=SC1091
    (. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-$DOTFILES_OS}")
  fi
}

# "1m 05s" / "42s"
format_duration() {
  local seconds=$1
  if (( seconds >= 60 )); then
    printf '%dm %02ds' $((seconds / 60)) $((seconds % 60))
  else
    printf '%ds' "$seconds"
  fi
}

print_info() {
  printf '  %s\n' "$*"
}

print_success() {
  printf '  %s✓%s %s\n' "$COLOUR_GREEN" "$COLOUR_RESET" "$*"
}

print_warning() {
  printf '  %s!%s %s\n' "$COLOUR_YELLOW" "$COLOUR_RESET" "$*" >&2
}

exit_with_error() {
  printf '%s✗ %s%s\n' "$COLOUR_RED" "$*" "$COLOUR_RESET" >&2
  exit 1
}

# /Users/me/x → ~/x for display.
path_with_tilde() {
  local tilde='~'
  printf '%s' "${1/#$HOME/$tilde}"
}

# --- running commands ----------------------------------------------------------

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

# Run a command, or only print it in dry-run mode.
run() {
  if [[ $DRY_RUN == 1 ]]; then
    printf '  %s[dry-run]%s %s\n' "$COLOUR_YELLOW" "$COLOUR_RESET" "$*"
  else
    "$@"
  fi
}

# Write stdin to a root-owned file (tee through sudo); `-a` appends. In a dry run
# the input is read and discarded, so the pipe feeding it doesn't break.
write_root_file() {
  local file=$1 append_flag=${2:-}

  if [[ $DRY_RUN == 1 ]]; then
    cat >/dev/null
    printf '  %s[dry-run]%s write %s\n' "$COLOUR_YELLOW" "$COLOUR_RESET" "$file"
    return 0
  fi

  local sudo_prefix=()
  if [[ $EUID -ne 0 ]]; then
    sudo_prefix=(sudo)
  fi

  if [[ $append_flag == -a ]]; then
    "${sudo_prefix[@]+"${sudo_prefix[@]}"}" tee -a "$file" >/dev/null
  else
    "${sudo_prefix[@]+"${sudo_prefix[@]}"}" tee "$file" >/dev/null
  fi
}

# sudo only when we are not already root (containers run as root).
run_as_root() {
  if [[ $EUID -eq 0 ]]; then
    run "$@"
  else
    run sudo "$@"
  fi
}

# Ask a yes/no question; -y (ASSUME_YES) answers yes.
confirm() {
  if [[ $ASSUME_YES == 1 ]]; then
    return 0
  fi

  local answer
  read -r -p "  $* [y/N] " answer
  [[ $answer =~ ^[Yy]$ ]]
}

# --- checklist -----------------------------------------------------------------

# A checklist on the terminal: ↑/↓ or j/k move, space ticks, a ticks all or
# none, enter confirms, q or esc cancels (nothing ticked). Lists taller than the
# terminal scroll; lines are cut to the terminal width.
#   in:  CHECKLIST_LABELS, CHECKLIST_DESCRIPTIONS, CHECKLIST_SELECTED (1 = ticked)
#   out: CHECKLIST_SELECTED
# choose_with_checklist "<title>" "<what enter does, e.g. enter update>"
choose_with_checklist() {
  local title=$1 enter_hint=$2
  local item_count=${#CHECKLIST_LABELS[@]} cursor_row=0 item_index

  # Labels line up in one column, at least 13 and at most 60 characters wide.
  CHECKLIST_LABEL_WIDTH=13
  for ((item_index = 0; item_index < item_count; item_index++)); do
    if (( ${#CHECKLIST_LABELS[item_index]} > CHECKLIST_LABEL_WIDTH )); then
      CHECKLIST_LABEL_WIDTH=${#CHECKLIST_LABELS[item_index]}
    fi
  done
  if (( CHECKLIST_LABEL_WIDTH > 60 )); then
    CHECKLIST_LABEL_WIDTH=60
  fi

  # Show as many rows as fit; longer lists scroll with the cursor.
  CHECKLIST_TERMINAL_WIDTH=$(tput cols 2>/dev/null || echo 100)
  local terminal_height
  terminal_height=$(tput lines 2>/dev/null || echo 30)
  CHECKLIST_VISIBLE_ROWS=$item_count
  CHECKLIST_SCROLLS=0
  if (( item_count > terminal_height - 6 )); then
    CHECKLIST_VISIBLE_ROWS=$(( terminal_height - 6 ))
    if (( CHECKLIST_VISIBLE_ROWS < 3 )); then
      CHECKLIST_VISIBLE_ROWS=3
    fi
    CHECKLIST_SCROLLS=1
  fi
  CHECKLIST_TOP_ROW=0
  local drawn_lines=$(( CHECKLIST_VISIBLE_ROWS + CHECKLIST_SCROLLS ))

  printf '\n%s%s%s  %s\n' "$COLOUR_BOLD" "$title" "$COLOUR_RESET" \
    "$(dimmed "↑↓ move · space select · a all/none · $enter_hint · q cancel")"
  local saved_terminal_settings
  saved_terminal_settings=$(stty -g)
  stty -echo                             # keys pressed between redraws stay off screen
  printf '\e[?25l'                       # hide the cursor while the menu is up
  trap 'stty "$saved_terminal_settings"; printf "\e[?25h"; exit 130' INT
  _draw_checklist "$cursor_row"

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
        cursor_row=$(( (cursor_row + item_count - 1) % item_count ))
        ;;
      j)
        cursor_row=$(( (cursor_row + 1) % item_count ))
        ;;
      ' ')
        CHECKLIST_SELECTED[cursor_row]=$(( 1 - CHECKLIST_SELECTED[cursor_row] ))
        ;;
      a)
        # Everything ticked → untick all; otherwise tick all.
        all_selected=1
        for ((item_index = 0; item_index < item_count; item_index++)); do
          if [[ ${CHECKLIST_SELECTED[item_index]} != 1 ]]; then
            all_selected=0
          fi
        done
        for ((item_index = 0; item_index < item_count; item_index++)); do
          CHECKLIST_SELECTED[item_index]=$(( 1 - all_selected ))
        done
        ;;
      '')
        break
        ;;
      q)
        for ((item_index = 0; item_index < item_count; item_index++)); do
          CHECKLIST_SELECTED[item_index]=0
        done
        break
        ;;
      *)
        continue
        ;;
    esac

    # Keep the cursor inside the visible window.
    if (( cursor_row < CHECKLIST_TOP_ROW )); then
      CHECKLIST_TOP_ROW=$cursor_row
    elif (( cursor_row >= CHECKLIST_TOP_ROW + CHECKLIST_VISIBLE_ROWS )); then
      CHECKLIST_TOP_ROW=$(( cursor_row - CHECKLIST_VISIBLE_ROWS + 1 ))
    fi

    printf '\e[%dA' "$drawn_lines"       # back to the first row and redraw
    _draw_checklist "$cursor_row"
  done

  stty "$saved_terminal_settings"
  printf '\e[?25h'
  trap - INT
}

# "…/start of a long text" → at most <width> characters, keeping the end.
_shorten_from_left() {
  local text=$1 width=$2
  if (( ${#text} > width )); then
    printf '…%s' "${text:$(( ${#text} - width + 1 ))}"
  else
    printf '%s' "$text"
  fi
}

_draw_checklist() {
  local cursor_row=$1 item_index checkbox pointer label description
  local last_row=$(( CHECKLIST_TOP_ROW + CHECKLIST_VISIBLE_ROWS ))
  # Room left for the description: "  ❯ [x] <label> <description>"
  local description_width=$(( CHECKLIST_TERMINAL_WIDTH - CHECKLIST_LABEL_WIDTH - 10 ))

  for ((item_index = CHECKLIST_TOP_ROW; item_index < last_row; item_index++)); do
    if [[ ${CHECKLIST_SELECTED[item_index]} == 1 ]]; then
      checkbox="${COLOUR_GREEN}[x]${COLOUR_RESET}"
    else
      checkbox="[ ]"
    fi

    printf -v label "%-${CHECKLIST_LABEL_WIDTH}s" "$(_shorten_from_left "${CHECKLIST_LABELS[item_index]}" "$CHECKLIST_LABEL_WIDTH")"
    if (( item_index == cursor_row )); then
      pointer="${COLOUR_BLUE}❯${COLOUR_RESET}"
      label="${COLOUR_BOLD}${label}${COLOUR_RESET}"
    else
      pointer=" "
    fi

    description=${CHECKLIST_DESCRIPTIONS[item_index]}
    if (( description_width > 0 && ${#description} > description_width )); then
      description="${description:0:$(( description_width - 1 ))}…"
    fi
    printf '\e[2K  %s %s %s %s\n' "$pointer" "$checkbox" "$label" "$(dimmed "$description")"
  done

  if (( CHECKLIST_SCROLLS == 1 )); then
    printf '\e[2K  %s\n' "$(dimmed "rows $(( CHECKLIST_TOP_ROW + 1 ))–$last_row of ${#CHECKLIST_LABELS[@]} · ↑↓ scrolls")"
  fi
}

# --- platform ------------------------------------------------------------------

# Detect the platform once. DOTFILES_OS is one of: macos arch fedora debian
detect_operating_system() {
  if [[ -n ${DOTFILES_OS:-} ]]; then
    return 0
  fi

  if [[ $(uname -s) == Darwin ]]; then
    DOTFILES_OS=macos
  elif [[ -r /etc/os-release ]]; then
    local ID="" ID_LIKE=""
    # shellcheck disable=SC1091
    . /etc/os-release
    case " $ID $ID_LIKE " in
      *" arch "*)                  DOTFILES_OS=arch ;;
      *" fedora "*|*" rhel "*)     DOTFILES_OS=fedora ;;
      *" debian "*|*" ubuntu "*)   DOTFILES_OS=debian ;;
      *) exit_with_error "Unsupported distribution: ID=$ID ID_LIKE=$ID_LIKE" ;;
    esac
  else
    exit_with_error "Cannot detect operating system"
  fi

  export DOTFILES_OS
}

is_macos() {
  [[ $DOTFILES_OS == macos ]]
}

is_linux() {
  [[ $DOTFILES_OS != macos ]]
}

# --- files and downloads -------------------------------------------------------

# Read a package list: strips comments and blank lines.
read_package_list() {
  sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$1"
}

# Download a URL to a file (curl preferred, wget fallback).
download_file() {
  local url=$1 output_file=$2
  if command_exists curl; then
    run curl -fsSL --retry 3 -o "$output_file" "$url"
  else
    run wget -q -O "$output_file" "$url"
  fi
}
