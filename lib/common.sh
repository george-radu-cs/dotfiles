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
# none, enter confirms, q or esc cancels (nothing ticked).
#   in:  CHECKLIST_LABELS, CHECKLIST_DESCRIPTIONS, CHECKLIST_SELECTED (1 = ticked)
#   out: CHECKLIST_SELECTED
# choose_with_checklist "<title>" "<what enter does, e.g. enter update>"
#
# Every row shows its whole text: a long description wraps under the
# description column, a long label gets lines of its own. Lists taller than
# the terminal scroll. The menu always draws the same number of lines, so each
# redraw lands exactly on the previous one; resizing the terminal redraws it.
choose_with_checklist() {
  local title=$1 enter_hint=$2
  local item_count=${#CHECKLIST_LABELS[@]} cursor_row=0 item_index
  CHECKLIST_TOP_ROW=0

  printf '\n%s%s%s  %s\n' "$COLOUR_BOLD" "$title" "$COLOUR_RESET" \
    "$(dimmed "↑↓ move · space select · a all/none · $enter_hint · q cancel")"
  local saved_terminal_settings
  saved_terminal_settings=$(stty -g)
  stty -echo                             # keys pressed between redraws stay off screen
  printf '\e[?25l'                       # hide the cursor while the menu is up
  trap 'stty "$saved_terminal_settings"; printf "\e[?25h"; exit 130' INT
  CHECKLIST_TERMINAL_RESIZED=0
  trap 'CHECKLIST_TERMINAL_RESIZED=1' WINCH

  _lay_out_checklist
  _draw_checklist "$cursor_row"

  local pressed_key escape_sequence all_selected read_status
  while :; do
    # Wait for a key, a second at a time, so a resize is picked up promptly.
    read_status=0
    IFS= read -rsn1 -t 1 pressed_key || read_status=$?
    if [[ $CHECKLIST_TERMINAL_RESIZED == 1 ]]; then
      _redraw_checklist_for_new_size "$cursor_row"
    fi
    if (( read_status != 0 )); then
      # bash 3.2 (macOS) reports a timeout like any failed read; while input is
      # still the terminal it was a timeout, otherwise input closed: cancel.
      if [[ -t 0 ]]; then
        continue
      fi
      pressed_key=q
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

    printf '\e[%dA' "$CHECKLIST_DRAWN_LINES"   # back to the first row and redraw
    _draw_checklist "$cursor_row"
  done

  stty "$saved_terminal_settings"
  printf '\e[?25h'
  trap - INT WINCH
}

# The terminal changed size: clear the old menu and wrap again for the new width.
_redraw_checklist_for_new_size() {
  local cursor_row=$1
  CHECKLIST_TERMINAL_RESIZED=0
  printf '\e[%dA\e[J' "$CHECKLIST_DRAWN_LINES"
  _lay_out_checklist
  _draw_checklist "$cursor_row"
}

# Widths, row heights and the size of the drawing area for the current terminal.
_lay_out_checklist() {
  local item_count=${#CHECKLIST_LABELS[@]} item_index
  # The size straight from the terminal device (tput can miss a resize).
  local terminal_height terminal_size
  terminal_size=$(stty size </dev/tty 2>/dev/null || true)
  terminal_height=${terminal_size% *}
  CHECKLIST_TERMINAL_WIDTH=${terminal_size#* }
  if [[ ! $terminal_height =~ ^[0-9]+$ || ! $CHECKLIST_TERMINAL_WIDTH =~ ^[0-9]+$ || $CHECKLIST_TERMINAL_WIDTH == 0 ]]; then
    terminal_height=$(tput lines 2>/dev/null || echo 30)
    CHECKLIST_TERMINAL_WIDTH=$(tput cols 2>/dev/null || echo 100)
  fi

  # Labels line up in one column: as wide as the longest label, at least 13
  # characters, at most 40 or half the terminal. Longer labels get their own lines.
  local widest_allowed=$(( (CHECKLIST_TERMINAL_WIDTH - 8) / 2 ))
  if (( widest_allowed > 40 )); then
    widest_allowed=40
  fi
  CHECKLIST_LABEL_WIDTH=13
  for ((item_index = 0; item_index < item_count; item_index++)); do
    if (( ${#CHECKLIST_LABELS[item_index]} > CHECKLIST_LABEL_WIDTH && ${#CHECKLIST_LABELS[item_index]} <= widest_allowed )); then
      CHECKLIST_LABEL_WIDTH=${#CHECKLIST_LABELS[item_index]}
    fi
  done

  # "  ❯ [x] " is 8 characters, then the label and a space; one column stays
  # free so a full line never makes the terminal wrap on its own.
  CHECKLIST_DESCRIPTION_WIDTH=$(( CHECKLIST_TERMINAL_WIDTH - CHECKLIST_LABEL_WIDTH - 10 ))
  if (( CHECKLIST_DESCRIPTION_WIDTH < 20 )); then
    CHECKLIST_DESCRIPTION_WIDTH=20
  fi

  # Wrap every row once; drawing reuses the text (CHECKLIST_ROW_TEXTS) and heights.
  CHECKLIST_ROW_TEXTS=()
  CHECKLIST_ROW_HEIGHTS=()
  local total_lines=0 row_text row_height
  for ((item_index = 0; item_index < item_count; item_index++)); do
    row_text=$(_checklist_row_lines "$item_index")
    row_height=$(printf '%s\n' "$row_text" | wc -l | tr -d ' ')
    CHECKLIST_ROW_TEXTS[item_index]=$row_text
    CHECKLIST_ROW_HEIGHTS[item_index]=$row_height
    total_lines=$(( total_lines + row_height ))
  done

  # Everything fits: draw it all. Otherwise a window of rows plus a status line.
  local available_lines=$(( terminal_height - 6 ))
  if (( available_lines < 4 )); then
    available_lines=4
  fi
  if (( total_lines <= available_lines )); then
    CHECKLIST_SCROLLS=0
    CHECKLIST_WINDOW_LINES=$total_lines
    CHECKLIST_DRAWN_LINES=$total_lines
  else
    CHECKLIST_SCROLLS=1
    CHECKLIST_WINDOW_LINES=$(( available_lines - 1 ))
    CHECKLIST_DRAWN_LINES=$available_lines
  fi
}

# The plain-text lines of one row after the "  ❯ [x] " prefix: the label
# (padded to the label column, or on lines of its own when longer) and the
# description wrapped under the description column. Lines after the first start
# with spaces up to the right column.
_checklist_row_lines() {
  local item_index=$1
  local label=${CHECKLIST_LABELS[item_index]} description=${CHECKLIST_DESCRIPTIONS[item_index]}
  local description_indent label_indent
  printf -v description_indent '%*s' $(( CHECKLIST_LABEL_WIDTH + 9 )) ''
  printf -v label_indent '%*s' 8 ''

  local description_lines=() wrapped_line
  if [[ -n $description ]]; then
    while IFS= read -r wrapped_line; do
      description_lines+=("$wrapped_line")
    done < <(printf '%s\n' "$description" | fold -s -w "$CHECKLIST_DESCRIPTION_WIDTH" | sed 's/ *$//')
  fi

  local line_number
  if (( ${#label} <= CHECKLIST_LABEL_WIDTH )); then
    printf "%-${CHECKLIST_LABEL_WIDTH}s %s\n" "$label" "${description_lines[0]:-}"
    for ((line_number = 1; line_number < ${#description_lines[@]}; line_number++)); do
      printf '%s%s\n' "$description_indent" "${description_lines[line_number]}"
    done
    return
  fi

  # A label longer than the column: its own line(s), then the description
  # under it, using the full width.
  local text_width=$(( CHECKLIST_TERMINAL_WIDTH - 10 ))
  local label_lines=()
  while IFS= read -r wrapped_line; do
    label_lines+=("$wrapped_line")
  done < <(printf '%s\n' "$label" | fold -w "$text_width")
  printf '%s\n' "${label_lines[0]}"
  for ((line_number = 1; line_number < ${#label_lines[@]}; line_number++)); do
    printf '%s%s\n' "$label_indent" "${label_lines[line_number]}"
  done
  if [[ -n $description ]]; then
    while IFS= read -r wrapped_line; do
      printf '%s%s\n' "$label_indent" "$wrapped_line"
    done < <(printf '%s\n' "$description" | fold -s -w "$text_width" | sed 's/ *$//')
  fi
}

_draw_checklist() {
  local cursor_row=$1 item_count=${#CHECKLIST_LABELS[@]}

  # Scroll so the cursor's row is inside the window.
  if (( cursor_row < CHECKLIST_TOP_ROW )); then
    CHECKLIST_TOP_ROW=$cursor_row
  fi
  local lines_needed row_index
  while :; do
    lines_needed=0
    for ((row_index = CHECKLIST_TOP_ROW; row_index <= cursor_row; row_index++)); do
      lines_needed=$(( lines_needed + CHECKLIST_ROW_HEIGHTS[row_index] ))
    done
    if (( lines_needed <= CHECKLIST_WINDOW_LINES || CHECKLIST_TOP_ROW == cursor_row )); then
      break
    fi
    CHECKLIST_TOP_ROW=$(( CHECKLIST_TOP_ROW + 1 ))
  done

  local drawn_lines=0 last_drawn_row=$CHECKLIST_TOP_ROW
  local checkbox pointer row_line first_line label_part
  for ((row_index = CHECKLIST_TOP_ROW; row_index < item_count; row_index++)); do
    if (( drawn_lines + CHECKLIST_ROW_HEIGHTS[row_index] > CHECKLIST_WINDOW_LINES && row_index > CHECKLIST_TOP_ROW )); then
      break
    fi
    last_drawn_row=$row_index

    if [[ ${CHECKLIST_SELECTED[row_index]} == 1 ]]; then
      checkbox="${COLOUR_GREEN}[x]${COLOUR_RESET}"
    else
      checkbox="[ ]"
    fi
    if (( row_index == cursor_row )); then
      pointer="${COLOUR_BLUE}❯${COLOUR_RESET}"
    else
      pointer=" "
    fi

    first_line=1
    while IFS= read -r row_line; do
      if (( drawn_lines >= CHECKLIST_WINDOW_LINES )); then
        break
      fi
      if (( first_line == 1 )); then
        # The label (bold under the cursor) and the start of the description (dimmed).
        label_part=${row_line:0:$CHECKLIST_LABEL_WIDTH}
        if (( row_index == cursor_row )); then
          label_part="${COLOUR_BOLD}${label_part}${COLOUR_RESET}"
        fi
        if (( ${#CHECKLIST_LABELS[row_index]} > CHECKLIST_LABEL_WIDTH )); then
          label_part=$row_line                # a long label fills the line itself
          if (( row_index == cursor_row )); then
            label_part="${COLOUR_BOLD}${label_part}${COLOUR_RESET}"
          fi
          printf '\e[2K  %s %s %s\n' "$pointer" "$checkbox" "$label_part"
        else
          printf '\e[2K  %s %s %s %s\n' "$pointer" "$checkbox" "$label_part" "$(dimmed "${row_line:$(( CHECKLIST_LABEL_WIDTH + 1 ))}")"
        fi
        first_line=0
      else
        printf '\e[2K%s\n' "$(dimmed "$row_line")"
      fi
      drawn_lines=$(( drawn_lines + 1 ))
    done <<<"${CHECKLIST_ROW_TEXTS[row_index]}"
  done

  # Pad to the same height every time, so the next redraw lands in place.
  while (( drawn_lines < CHECKLIST_WINDOW_LINES )); do
    printf '\e[2K\n'
    drawn_lines=$(( drawn_lines + 1 ))
  done
  if (( CHECKLIST_SCROLLS == 1 )); then
    printf '\e[2K  %s\n' "$(dimmed "rows $(( CHECKLIST_TOP_ROW + 1 ))–$(( last_drawn_row + 1 )) of $item_count · ↑↓ scrolls")"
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
