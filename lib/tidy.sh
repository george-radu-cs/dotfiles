# shellcheck shell=bash
# shellcheck disable=SC2154  # colour variables come from lib/common.sh
# dotctl tidy — find what takes disk space and can go, report it, then let you
# pick what to remove:
#   Projects  build output in your code folders (node_modules, target/, build/,
#             .venv, …), split into untouched-for-a-while and recent
#   Caches    language and package manager caches (Go, npm, Bun, uv, pip,
#             Maven, Gradle, Cargo, mise, Homebrew, Xcode, pacman/dnf/apt, logs)
#   Docker    build cache, unused images, stopped containers, unused volumes
# Where a tool has its own cleanup command it is used (go clean, uv cache clean,
# brew cleanup, docker … prune), otherwise the folder is deleted.
#
# Each item is marked:
#   safe     a cache; it fills itself again when needed
#   rebuild  build output or downloads; the next build or install recreates it
#   careful  may hold something you want (Docker volumes, the offline Maven repo)
# Safe items and build output of projects untouched for TIDY_OLDER_THAN_DAYS are
# ticked by default.

TIDY_OLDER_THAN_DAYS="${TIDY_OLDER_THAN_DAYS:-30}"
TIDY_SEARCH_PATHS=("${TIDY_SEARCH_PATHS[@]+"${TIDY_SEARCH_PATHS[@]}"}")
TIDY_REPORT_ONLY="${TIDY_REPORT_ONLY:-0}"
TIDY_BIG_FILES="${TIDY_BIG_FILES:-0}"

# Items found by the scan, as parallel arrays (bash 3.2 has no associative arrays).
TIDY_CATEGORIES=()
TIDY_LABELS=()
TIDY_SIZES_KB=()
TIDY_SAFETY=()
TIDY_TICKED_BY_DEFAULT=()
TIDY_HINTS=()
TIDY_COMMANDS=()      # a shell command, or "" when TIDY_PATH_LISTS holds folders to delete
TIDY_PATH_LISTS=()    # newline-separated folders

# --- sizes ---------------------------------------------------------------------

# Total size in KB of the given folders (0 when none exist).
_size_in_kb() {
  if [[ $# -eq 0 ]]; then
    echo 0
    return
  fi
  du -sk "$@" 2>/dev/null | awk '{ total += $1 } END { print total + 0 }'
}

# 2097152 → "2.0 GB"
_human_size() {
  awk -v kilobytes="$1" 'BEGIN {
    if (kilobytes >= 1048576) printf "%.1f GB", kilobytes / 1048576
    else if (kilobytes >= 1024) printf "%.0f MB", kilobytes / 1024
    else printf "%d KB", kilobytes
  }'
}

# Docker's "3.4GB (45%)" / "512MB" / "0B" → KB
_docker_size_to_kb() {
  awk -v size_text="$1" 'BEGIN {
    match(size_text, /^[0-9.]+/)
    number = substr(size_text, RSTART, RLENGTH) + 0
    unit = substr(size_text, RSTART + RLENGTH, 2)
    if (unit ~ /^T/) number *= 1073741824
    else if (unit ~ /^G/) number *= 1048576
    else if (unit ~ /^M/) number *= 1024
    else if (unit ~ /^[kK]/) number *= 1
    else number /= 1024
    printf "%d", number
  }'
}

# Free space in KB on the disk that holds $HOME.
_free_space_kb() {
  df -k "$HOME" | awk 'NR == 2 { print $4 }'
}

# --- collecting items ----------------------------------------------------------

# _add_tidy_item <category> <label> <size KB> <safety> <ticked 0/1> <hint> <command> [folders]
_add_tidy_item() {
  local category=$1 label=$2 size_kb=$3 safety=$4 ticked=$5 hint=$6 command=$7 folders=${8:-}
  if (( size_kb < 1024 )); then
    return                                     # under 1 MB is not worth a line
  fi

  TIDY_CATEGORIES+=("$category")
  TIDY_LABELS+=("$label")
  TIDY_SIZES_KB+=("$size_kb")
  TIDY_SAFETY+=("$safety")
  TIDY_TICKED_BY_DEFAULT+=("$ticked")
  TIDY_HINTS+=("$hint")
  TIDY_COMMANDS+=("$command")
  TIDY_PATH_LISTS+=("$folders")
}

# A cache folder removed with a command (or deleted when the command is empty).
_add_cache_item() {
  local label=$1 folder=$2 safety=$3 ticked=$4 hint=$5 command=${6:-}
  if [[ ! -d $folder ]]; then
    return
  fi

  local size_kb
  size_kb=$(_size_in_kb "$folder")
  if [[ -n $command ]]; then
    _add_tidy_item Caches "$label" "$size_kb" "$safety" "$ticked" "$hint" "$command"
  else
    _add_tidy_item Caches "$label" "$size_kb" "$safety" "$ticked" "$hint" "" "$folder"
  fi
}

# --- projects ------------------------------------------------------------------

# Code folders to search: --path, or the usual places that exist.
_project_search_paths() {
  if [[ ${#TIDY_SEARCH_PATHS[@]} -gt 0 ]]; then
    printf '%s\n' "${TIDY_SEARCH_PATHS[@]}"
    return
  fi

  local candidate
  for candidate in Personal Work Projects projects src code dev Developer; do
    if [[ -d $HOME/$candidate ]]; then
      printf '%s\n' "$HOME/$candidate"
    fi
  done
}

# What kind of build output a folder is, judged by the project files next to
# it; nothing when it is not build output (a folder called build/ with sources).
_build_output_kind() {
  local folder=$1
  local project_directory folder_name
  project_directory=$(dirname "$folder")
  folder_name=$(basename "$folder")

  case $folder_name in
    node_modules)
      if [[ -f $project_directory/package.json ]]; then
        echo "node_modules|npm install / bun install"
      fi
      ;;
    .next)
      if [[ -f $project_directory/package.json ]]; then
        echo "Next.js .next|next build"
      fi
      ;;
    target)
      if [[ -f $project_directory/Cargo.toml ]]; then
        echo "Rust target/|cargo build"
      elif [[ -f $project_directory/pom.xml ]]; then
        echo "Maven target/|mvn package"
      fi
      ;;
    build)
      if compgen -G "$project_directory/build.gradle*" >/dev/null || compgen -G "$project_directory/settings.gradle*" >/dev/null; then
        echo "Gradle build/|gradle build"
      elif [[ -f $project_directory/CMakeLists.txt || -f $folder/CMakeCache.txt ]]; then
        echo "CMake build/|cmake --build"
      elif [[ -f $project_directory/pubspec.yaml ]]; then
        echo "Flutter build/|flutter build"
      fi
      ;;
    .gradle)
      if compgen -G "$project_directory/build.gradle*" >/dev/null || compgen -G "$project_directory/settings.gradle*" >/dev/null; then
        echo "Gradle .gradle/|gradle build"
      fi
      ;;
    .venv)
      if [[ -f $folder/pyvenv.cfg ]]; then
        echo "Python .venv|uv sync"
      fi
      ;;
    .zig-cache | zig-out)
      if [[ -f $project_directory/build.zig ]]; then
        echo "Zig cache|zig build"
      fi
      ;;
    .dart_tool)
      if [[ -f $project_directory/pubspec.yaml ]]; then
        echo "Dart .dart_tool|flutter pub get"
      fi
      ;;
  esac
}

# A file dated TIDY_OLDER_THAN_DAYS ago, to compare project activity against.
_make_age_reference_file() {
  local reference_file=$1 reference_date
  if is_macos; then
    reference_date=$(date -v-"${TIDY_OLDER_THAN_DAYS}"d +%Y%m%d%H%M)
  else
    reference_date=$(date -d "$TIDY_OLDER_THAN_DAYS days ago" +%Y%m%d%H%M)
  fi
  touch -t "$reference_date" "$reference_file"
}

# Has anything in the project (other than build output and .git) changed since
# the reference date?
_project_is_recent() {
  local project_directory=$1 reference_file=$2
  local changed_file
  changed_file=$(find "$project_directory" -maxdepth 3 \
    \( -name node_modules -o -name target -o -name build -o -name .gradle -o -name .venv \
       -o -name .zig-cache -o -name zig-out -o -name .dart_tool -o -name .next -o -name .git \) -prune \
    -o -newer "$reference_file" -print -quit 2>/dev/null)
  [[ -n $changed_file ]]
}

_scan_projects() {
  local search_paths=() search_path
  while IFS= read -r search_path; do
    search_paths+=("$search_path")
  done < <(_project_search_paths)
  if [[ ${#search_paths[@]} -eq 0 ]]; then
    return
  fi

  print_info "scanning $(printf '%s ' "${search_paths[@]}" | sed "s|$HOME|~|g")for build output…"
  local reference_file
  reference_file=$(mktemp)
  _make_age_reference_file "$reference_file"

  # Every build-output folder, with its kind and whether the project is recent.
  local found_folders=() found_kinds=() found_hints=() found_ages=()
  local folder kind_and_hint
  while IFS= read -r -d '' folder; do
    kind_and_hint=$(_build_output_kind "$folder")
    if [[ -z $kind_and_hint ]]; then
      continue
    fi
    found_folders+=("$folder")
    found_kinds+=("${kind_and_hint%%|*}")
    found_hints+=("${kind_and_hint#*|}")
    if _project_is_recent "$(dirname "$folder")" "$reference_file"; then
      found_ages+=(recent)
    else
      found_ages+=(old)
    fi
  done < <(find "${search_paths[@]}" -name .git -prune -o -type d \
    \( -name node_modules -o -name target -o -name build -o -name .gradle -o -name .venv \
       -o -name .zig-cache -o -name zig-out -o -name .dart_tool -o -name .next \) -prune -print0 2>/dev/null)
  rm -f "$reference_file"

  if [[ ${#found_folders[@]} -eq 0 ]]; then
    return
  fi

  # One item per kind and age: "node_modules ×9" untouched, "node_modules ×3" recent.
  local kind age folder_index group_folders group_count group_hint
  local seen_kinds=" "
  for kind in "${found_kinds[@]}"; do
    if [[ $seen_kinds == *" $kind "* ]]; then
      continue
    fi
    seen_kinds+="$kind "

    for age in old recent; do
      group_folders=""
      group_count=0
      for ((folder_index = 0; folder_index < ${#found_folders[@]}; folder_index++)); do
        if [[ ${found_kinds[folder_index]} == "$kind" && ${found_ages[folder_index]} == "$age" ]]; then
          group_folders+="${found_folders[folder_index]}"$'\n'
          group_count=$((group_count + 1))
          group_hint=${found_hints[folder_index]}
        fi
      done
      if (( group_count == 0 )); then
        continue
      fi

      local group_size_kb folder_list=()
      while IFS= read -r folder; do
        if [[ -n $folder ]]; then
          folder_list+=("$folder")
        fi
      done <<<"$group_folders"
      group_size_kb=$(_size_in_kb "${folder_list[@]}")

      if [[ $age == old ]]; then
        _add_tidy_item Projects "$kind ×$group_count, untouched ${TIDY_OLDER_THAN_DAYS}+ days" "$group_size_kb" rebuild 1 \
          "rebuild with: $group_hint" "" "$group_folders"
      else
        _add_tidy_item Projects "$kind ×$group_count, recent" "$group_size_kb" rebuild 0 \
          "rebuild with: $group_hint" "" "$group_folders"
      fi
    done
  done
}

# --- caches --------------------------------------------------------------------

_scan_caches() {
  print_info "measuring caches…"
  local user_cache_directory="$XDG_CACHE_HOME"
  if is_macos; then
    user_cache_directory="$HOME/Library/Caches"
  fi

  if command_exists go; then
    _add_cache_item "Go build cache" "$(go env GOCACHE)" safe 1 "go clean -cache" "go clean -cache"
    _add_cache_item "Go module cache" "$(go env GOMODCACHE)" rebuild 0 "downloaded again by the next build" "go clean -modcache"
  fi
  if command_exists npm; then
    _add_cache_item "npm cache" "$HOME/.npm/_cacache" safe 1 "npm cache clean" "npm cache clean --force"
  fi
  if command_exists bun; then
    _add_cache_item "Bun cache" "$HOME/.bun/install/cache" safe 1 "bun pm cache rm" "bun pm cache rm"
  fi
  if command_exists uv; then
    _add_cache_item "uv cache" "$(uv cache dir 2>/dev/null)" safe 1 "uv cache clean" "uv cache clean"
  fi
  if command_exists python3; then
    _add_cache_item "pip cache" "$user_cache_directory/pip" safe 1 "pip cache purge" "python3 -m pip cache purge"
  fi
  _add_cache_item "Maven repository" "$HOME/.m2/repository" careful 0 "offline builds need it; downloaded again otherwise"
  _add_cache_item "Gradle caches" "$HOME/.gradle/caches" rebuild 0 "downloaded again by the next build"
  if [[ -d $HOME/.cargo/registry ]]; then
    local cargo_size_kb
    cargo_size_kb=$(_size_in_kb "$HOME/.cargo/registry/cache" "$HOME/.cargo/registry/src")
    _add_tidy_item Caches "Cargo registry" "$cargo_size_kb" rebuild 0 "crates downloaded again by the next build" "" \
      "$HOME/.cargo/registry/cache"$'\n'"$HOME/.cargo/registry/src"$'\n'
  fi
  if command_exists mise; then
    _add_cache_item "mise downloads" "$user_cache_directory/mise" safe 1 "mise cache clear" "mise cache clear"
    _scan_unused_mise_versions
  fi
  if command_exists brew; then
    _scan_homebrew_cleanup
  fi
  if is_macos; then
    _add_cache_item "Xcode DerivedData" "$HOME/Library/Developer/Xcode/DerivedData" safe 1 "Xcode rebuilds it"
  fi
  if is_linux; then
    _scan_linux_system_caches
  fi
}

# Tool versions no mise config uses any more (mise prune).
_scan_unused_mise_versions() {
  local unused_versions=() tool_version install_folders=()
  while IFS= read -r tool_version; do
    if [[ -n $tool_version ]]; then
      unused_versions+=("$tool_version")
      install_folders+=("$XDG_DATA_HOME/mise/installs/${tool_version%@*}/${tool_version#*@}")
    fi
  done < <(mise prune --dry-run 2>&1 | grep -o 'mise [^ ]* is prunable' | awk '{ print $2 }' | sort -u || true)
  if [[ ${#unused_versions[@]} -eq 0 ]]; then
    return
  fi

  # Never ticked: a version installed by hand (not through a config) shows up here too.
  _add_tidy_item Caches "mise unused versions" "$(_size_in_kb "${install_folders[@]}")" careful 0 \
    "no config uses: ${unused_versions[*]}" "mise prune --yes"
}

# What `brew cleanup` would free: old versions and downloads.
_scan_homebrew_cleanup() {
  local cleanup_estimate size_kb
  cleanup_estimate=$(brew cleanup --prune=all -n 2>/dev/null | sed -n 's/.*free approximately \([0-9.]*[KMGT]*B\).*/\1/p' | tail -n 1)
  if [[ -z $cleanup_estimate ]]; then
    return
  fi
  size_kb=$(_docker_size_to_kb "$cleanup_estimate")
  _add_tidy_item Caches "Homebrew old versions" "$size_kb" safe 1 "brew cleanup" "brew cleanup --prune=all"
}

_scan_linux_system_caches() {
  case $DOTFILES_OS in
    arch)
      _add_cache_item "pacman package cache" /var/cache/pacman/pkg safe 1 \
        "keeps the installed versions" "sudo pacman -Sc --noconfirm"
      ;;
    fedora)
      _add_cache_item "dnf cache" /var/cache/dnf safe 1 "dnf clean all" "sudo dnf clean all"
      ;;
    debian)
      _add_cache_item "apt package cache" /var/cache/apt/archives safe 1 "apt-get clean" "sudo apt-get clean"
      ;;
  esac

  if command_exists journalctl; then
    local journal_usage size_kb
    journal_usage=$(journalctl --disk-usage 2>/dev/null | grep -o '[0-9.]*[KMGT]' | head -n 1)
    if [[ -n $journal_usage ]]; then
      size_kb=$(_docker_size_to_kb "${journal_usage}B")
      _add_tidy_item Caches "system logs (journal)" "$size_kb" safe 1 \
        "keeps the last two weeks" "sudo journalctl --vacuum-time=14d"
    fi
  fi

  if [[ -d $XDG_DATA_HOME/Trash/files ]]; then
    _add_tidy_item Caches "Trash" "$(_size_in_kb "$XDG_DATA_HOME/Trash/files")" careful 0 "empties the Trash" "" \
      "$XDG_DATA_HOME/Trash/files"$'\n'"$XDG_DATA_HOME/Trash/info"$'\n'
  fi
}

# --- Docker --------------------------------------------------------------------

_scan_docker() {
  if ! command_exists docker || ! docker info >/dev/null 2>&1; then
    return
  fi

  print_info "asking Docker…"
  local type_and_size docker_type reclaimable
  while IFS= read -r type_and_size; do
    docker_type=${type_and_size%%|*}
    reclaimable=$(_docker_size_to_kb "${type_and_size#*|}")
    case $docker_type in
      "Build Cache")
        _add_tidy_item Docker "Docker build cache" "$reclaimable" safe 1 "docker builder prune" "docker builder prune -af"
        ;;
      Images)
        _add_tidy_item Docker "Docker unused images" "$reclaimable" rebuild 0 "pulled again when needed" "docker image prune -af"
        ;;
      Containers)
        _add_tidy_item Docker "Docker stopped containers" "$reclaimable" careful 0 "their changes are lost" "docker container prune -f"
        ;;
      "Local Volumes")
        _add_tidy_item Docker "Docker unused volumes" "$reclaimable" careful 0 "databases and other data in volumes are lost" "docker volume prune -af"
        ;;
    esac
  done < <(docker system df --format '{{.Type}}|{{.Reclaimable}}' 2>/dev/null)
}

# --- report --------------------------------------------------------------------

# The order to show items in: by category (Projects, Caches, Docker), largest
# first. Sets TIDY_DISPLAY_ORDER to item indexes.
_sort_items() {
  local item_index category_rank sort_input=""
  for ((item_index = 0; item_index < ${#TIDY_LABELS[@]}; item_index++)); do
    case ${TIDY_CATEGORIES[item_index]} in
      Projects) category_rank=1 ;;
      Caches)   category_rank=2 ;;
      *)        category_rank=3 ;;
    esac
    sort_input+="$category_rank ${TIDY_SIZES_KB[item_index]} $item_index"$'\n'
  done

  TIDY_DISPLAY_ORDER=()
  while read -r _ _ item_index; do
    TIDY_DISPLAY_ORDER+=("$item_index")
  done < <(printf '%s' "$sort_input" | sort -k1,1n -k2,2nr)
}

_safety_text() {
  case $1 in
    safe)    printf '%ssafe%s   ' "$COLOUR_GREEN" "$COLOUR_RESET" ;;
    rebuild) printf '%srebuild%s' "$COLOUR_YELLOW" "$COLOUR_RESET" ;;
    careful) printf '%scareful%s' "$COLOUR_RED" "$COLOUR_RESET" ;;
  esac
}

_print_report() {
  local category item_index total_kb=0 ticked_kb=0 printed_heading
  for category in Projects Caches Docker; do
    printed_heading=0
    for item_index in "${TIDY_DISPLAY_ORDER[@]}"; do
      if [[ ${TIDY_CATEGORIES[item_index]} != "$category" ]]; then
        continue
      fi
      if (( printed_heading == 0 )); then
        printf '\n%s%s%s\n' "$COLOUR_BOLD" "$category" "$COLOUR_RESET"
        printed_heading=1
      fi
      printf '  %9s  %s  %-42s %s\n' "$(_human_size "${TIDY_SIZES_KB[item_index]}")" \
        "$(_safety_text "${TIDY_SAFETY[item_index]}")" "${TIDY_LABELS[item_index]}" "$(dimmed "${TIDY_HINTS[item_index]}")"
      total_kb=$((total_kb + TIDY_SIZES_KB[item_index]))
      if [[ ${TIDY_TICKED_BY_DEFAULT[item_index]} == 1 ]]; then
        ticked_kb=$((ticked_kb + TIDY_SIZES_KB[item_index]))
      fi
    done
  done

  printf '\n%sReclaimable: %s%s  (safe items and old project builds: %s)\n' \
    "$COLOUR_BOLD" "$(_human_size "$total_kb")" "$COLOUR_RESET" "$(_human_size "$ticked_kb")"
}

# Files over 1 GB in $HOME, for information only (--big-files).
_print_big_files() {
  print_info "looking for files over 1 GB in ~ (this can take a while)…"
  printf '\n%sBiggest files in ~ (not removed by tidy)%s\n' "$COLOUR_BOLD" "$COLOUR_RESET"
  local found_any=0 size_and_path
  while IFS= read -r size_and_path; do
    found_any=1
    printf '  %9s  %s\n' "$(_human_size "${size_and_path%%$'\t'*}")" "$(path_with_tilde "${size_and_path#*$'\t'}")"
  done < <(find "$HOME" -xdev -type f -size +1048576k -exec du -k {} + 2>/dev/null | sort -rn | head -n 20)
  if (( found_any == 0 )); then
    print_info "none"
  fi
}

# --- removing ------------------------------------------------------------------

_remove_item() {
  local item_index=$1
  print_section "${TIDY_LABELS[item_index]}  $(dimmed "$(_human_size "${TIDY_SIZES_KB[item_index]}")")"

  if [[ -n ${TIDY_COMMANDS[item_index]} ]]; then
    if [[ $DRY_RUN == 1 ]]; then
      printf '  %s[dry-run]%s %s\n' "$COLOUR_YELLOW" "$COLOUR_RESET" "${TIDY_COMMANDS[item_index]}"
    elif ! eval "${TIDY_COMMANDS[item_index]}"; then
      print_warning "${TIDY_LABELS[item_index]}: the cleanup command failed"
    fi
    return
  fi

  local folder
  while IFS= read -r folder; do
    if [[ -n $folder && -e $folder ]]; then
      run rm -rf -- "$folder"
    fi
  done <<<"${TIDY_PATH_LISTS[item_index]}"
}

tidy() {
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  if is_linux; then
    export MISE_ENV=linux
  fi

  _scan_projects
  _scan_caches
  _scan_docker

  if [[ ${#TIDY_LABELS[@]} -eq 0 ]]; then
    print_success "nothing over 1 MB to tidy"
    return 0
  fi
  _sort_items
  _print_report
  if [[ $TIDY_BIG_FILES == 1 ]]; then
    _print_big_files
  fi
  if [[ $TIDY_REPORT_ONLY == 1 ]]; then
    return 0
  fi

  # Choose: the checklist in a terminal, the ticked-by-default items with -y.
  local item_index
  CHECKLIST_LABELS=()
  CHECKLIST_DESCRIPTIONS=()
  CHECKLIST_SELECTED=()
  for item_index in "${TIDY_DISPLAY_ORDER[@]}"; do
    CHECKLIST_LABELS+=("${TIDY_LABELS[item_index]}")
    CHECKLIST_DESCRIPTIONS+=("$(_human_size "${TIDY_SIZES_KB[item_index]}") · ${TIDY_SAFETY[item_index]} · ${TIDY_HINTS[item_index]}")
    CHECKLIST_SELECTED+=("${TIDY_TICKED_BY_DEFAULT[item_index]}")
  done
  if [[ $ASSUME_YES != 1 ]]; then
    if [[ ! -t 0 || ! -t 1 ]]; then
      print_info "run $DOTFILES_COMMAND tidy in a terminal to choose, or add -y to remove the items ticked by default"
      return 0
    fi
    choose_with_checklist "Choose what to remove" "enter continue"
  fi

  local chosen_items=() chosen_kb=0 row_number
  for ((row_number = 0; row_number < ${#TIDY_DISPLAY_ORDER[@]}; row_number++)); do
    item_index=${TIDY_DISPLAY_ORDER[row_number]}
    if [[ ${CHECKLIST_SELECTED[row_number]} == 1 ]]; then
      chosen_items+=("$item_index")
      chosen_kb=$((chosen_kb + TIDY_SIZES_KB[item_index]))
    fi
  done
  if [[ ${#chosen_items[@]} -eq 0 ]]; then
    print_info "nothing selected, nothing removed"
    return 0
  fi

  if [[ $DRY_RUN != 1 ]] && ! confirm "Remove ${#chosen_items[@]} items (about $(_human_size "$chosen_kb"))?"; then
    print_info "nothing removed"
    return 0
  fi

  local free_before_kb free_after_kb
  free_before_kb=$(_free_space_kb)
  for item_index in "${chosen_items[@]}"; do
    _remove_item "$item_index"
  done
  free_after_kb=$(_free_space_kb)

  if [[ $DRY_RUN == 1 ]]; then
    print_success "would free about $(_human_size "$chosen_kb")"
  elif (( free_after_kb > free_before_kb )); then
    print_success "freed $(_human_size $((free_after_kb - free_before_kb))) (estimated $(_human_size "$chosen_kb"))"
  else
    print_success "done (estimated $(_human_size "$chosen_kb"); the disk may report it a little later)"
  fi
}
