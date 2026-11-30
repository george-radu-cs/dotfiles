# shellcheck shell=bash
# shellcheck disable=SC2154  # colour variables come from lib/common.sh
# dotctl tidy — find what takes disk space and can go.
#
#   1. Pick what to look at (a checklist of the checks this machine has; it
#      remembers your last choice), or name checks: dotctl tidy jetbrains go
#   2. A report: what each check found and how much space it takes
#   3. One checklist per check, split per folder where it makes sense (each
#      project's node_modules, each JetBrains IDE version, each emulator, …)
#   4. One confirmation, then everything chosen is removed
#
# Each item is marked:
#   safe     a cache or log; it fills itself again when needed
#   rebuild  build output or downloads; the next build or install recreates it
#   careful  may hold something you want (settings, emulators, Docker volumes)
# Safe items and build output of projects untouched for TIDY_OLDER_THAN_DAYS
# start ticked; careful items never do. Where a tool has its own cleanup command
# it is used (go clean, brew cleanup, docker … prune), otherwise the folder is
# deleted.

TIDY_OLDER_THAN_DAYS="${TIDY_OLDER_THAN_DAYS:-30}"
TIDY_SEARCH_PATHS=("${TIDY_SEARCH_PATHS[@]+"${TIDY_SEARCH_PATHS[@]}"}")
TIDY_REQUESTED_CHECKS=("${TIDY_REQUESTED_CHECKS[@]+"${TIDY_REQUESTED_CHECKS[@]}"}")
TIDY_REPORT_ONLY="${TIDY_REPORT_ONLY:-0}"
TIDY_BIG_FILES="${TIDY_BIG_FILES:-0}"
TIDY_SAVED_CHECKS_FILE="$XDG_STATE_HOME/dotfiles/tidy-checks"

# Every check, in the order they run and are shown.
TIDY_CHECK_IDS=(projects go node bun python java rust mise homebrew jetbrains vscode neovim texlive flutter android xcode docker logs backups system)

# Items found by the scan, as parallel arrays (bash 3.2 has no associative arrays).
TIDY_ITEM_CHECKS=()
TIDY_ITEM_LABELS=()
TIDY_ITEM_SIZES_KB=()
TIDY_ITEM_SAFETY=()
TIDY_ITEM_TICKED=()
TIDY_ITEM_HINTS=()
TIDY_ITEM_COMMANDS=()   # a shell command, or "" when TIDY_ITEM_FOLDERS holds what to delete
TIDY_ITEM_FOLDERS=()    # newline-separated files or folders
TIDY_NOTES=()           # lines for the report that are not removable items
TIDY_CURRENT_CHECK=""

# --- the checks ----------------------------------------------------------------

_check_label() {
  case $1 in
    projects)  echo "Projects" ;;
    go)        echo "Go" ;;
    node)      echo "npm / pnpm / Yarn" ;;
    bun)       echo "Bun" ;;
    python)    echo "Python" ;;
    java)      echo "Maven / Gradle" ;;
    rust)      echo "Rust" ;;
    mise)      echo "mise" ;;
    homebrew)  echo "Homebrew" ;;
    jetbrains) echo "JetBrains" ;;
    vscode)    echo "VS Code" ;;
    neovim)    echo "Neovim" ;;
    texlive)   echo "TeX Live" ;;
    flutter)   echo "Flutter" ;;
    android)   echo "Android" ;;
    xcode)     echo "Xcode" ;;
    docker)    echo "Docker" ;;
    logs)      echo "Logs" ;;
    backups)   echo "dotfiles backups" ;;
    system)    echo "System" ;;
  esac
}

_check_description() {
  case $1 in
    projects)  echo "build output in your code folders: node_modules, target/, build/, .venv… (slowest)" ;;
    go)        echo "build cache, module cache" ;;
    node)      echo "npm cache, pnpm store, Yarn cache" ;;
    bun)       echo "package cache" ;;
    python)    echo "uv and pip caches" ;;
    java)      echo "Maven repository, Gradle caches and wrapper versions" ;;
    rust)      echo "Cargo registry, toolchains other than the default" ;;
    mise)      echo "download cache, tool versions no config uses" ;;
    homebrew)  echo "old versions and downloads (brew cleanup)" ;;
    jetbrains) echo "caches, logs and settings of IDE versions" ;;
    vscode)    echo "caches and logs" ;;
    neovim)    echo "Mason packages, caches, logs" ;;
    texlive)   echo "update backups, older TeX Live years" ;;
    flutter)   echo "pub package cache" ;;
    android)   echo "system images, emulators, older build tools and NDKs" ;;
    xcode)     echo "DerivedData, archives, device support, simulators" ;;
    docker)    echo "build cache, unused images, stopped containers, unused volumes" ;;
    logs)      echo "application logs (macOS) or the system journal (Linux)" ;;
    backups)   echo "snapshots in ~/.dotfiles-backup" ;;
    system)    echo "package cache, orphaned packages, old kernels, crash dumps, thumbnails, Trash" ;;
  esac
}

# Is there anything for this check to look at on this machine?
_check_is_available() {
  case $1 in
    projects)  [[ -n $(_project_search_paths) ]] ;;
    go)        command_exists go ;;
    node)      command_exists npm || command_exists pnpm || command_exists yarn ;;
    bun)       command_exists bun ;;
    python)    command_exists uv || command_exists python3 ;;
    java)      [[ -d $HOME/.m2 || -d $HOME/.gradle ]] ;;
    rust)      command_exists rustup || [[ -d $HOME/.cargo ]] ;;
    mise)      command_exists mise ;;
    homebrew)  command_exists brew ;;
    jetbrains) [[ -d $(_jetbrains_cache_directory) ]] ;;
    vscode)    [[ -d $(_vscode_data_directory) ]] ;;
    neovim)    [[ -d $XDG_DATA_HOME/nvim ]] ;;
    texlive)   compgen -G "/usr/local/texlive/20*" >/dev/null ;;
    flutter)   [[ -d $HOME/.pub-cache ]] ;;
    android)   [[ -d $(_android_sdk_directory) || -d $HOME/.android/avd ]] ;;
    xcode)     is_macos && [[ -d $HOME/Library/Developer ]] ;;
    docker)    command_exists docker ;;
    logs)      is_macos || command_exists journalctl ;;
    backups)   [[ -d $HOME/.dotfiles-backup ]] ;;
    system)    is_linux ;;
    *)         false ;;
  esac
}

# --- sizes ---------------------------------------------------------------------

# Total size in KB of the given files and folders (0 when none exist).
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

# "3.4GB (45%)" / "512MB" / "12.5 MiB" / "0B" → KB
_size_text_to_kb() {
  awk -v size_text="$1" 'BEGIN {
    gsub(/ /, "", size_text)
    match(size_text, /^[0-9.]+/)
    number = substr(size_text, RSTART, RLENGTH) + 0
    unit = substr(size_text, RSTART + RLENGTH, 1)
    if (unit == "T") number *= 1073741824
    else if (unit == "G") number *= 1048576
    else if (unit == "M") number *= 1024
    else if (unit == "k" || unit == "K") number *= 1
    else number /= 1024
    printf "%d", number
  }'
}

# _plural 1 item items → "item"
_plural() {
  if (( $1 == 1 )); then
    echo "$2"
  else
    echo "$3"
  fi
}

# Free space in KB on the disk that holds $HOME.
_free_space_kb() {
  df -k "$HOME" | awk 'NR == 2 { print $4 }'
}

# --- collecting items ----------------------------------------------------------

# _add_item <label> <size KB> <safety> <ticked 0/1> <hint> <command> [folders]
# Items under 1 MB are left out; careful items are never ticked.
_add_item() {
  local label=$1 size_kb=$2 safety=$3 ticked=$4 hint=$5 command=$6 folders=${7:-}
  if (( size_kb < 1024 )); then
    return
  fi
  if [[ $safety == careful ]]; then
    ticked=0
  fi

  TIDY_ITEM_CHECKS+=("$TIDY_CURRENT_CHECK")
  TIDY_ITEM_LABELS+=("$label")
  TIDY_ITEM_SIZES_KB+=("$size_kb")
  TIDY_ITEM_SAFETY+=("$safety")
  TIDY_ITEM_TICKED+=("$ticked")
  TIDY_ITEM_HINTS+=("$hint")
  TIDY_ITEM_COMMANDS+=("$command")
  TIDY_ITEM_FOLDERS+=("$folders")
}

# A folder (or file) that is simply deleted.
_add_folder_item() {
  local label=$1 folder=$2 safety=$3 ticked=$4 hint=$5
  if [[ ! -e $folder ]]; then
    return
  fi
  _add_item "$label" "$(_size_in_kb "$folder")" "$safety" "$ticked" "$hint" "" "$folder"
}

# A folder whose size is measured, emptied by a tool's own command.
_add_command_item() {
  local label=$1 folder=$2 safety=$3 ticked=$4 hint=$5 command=$6
  if [[ -z $folder || ! -e $folder ]]; then
    return
  fi
  _add_item "$label" "$(_size_in_kb "$folder")" "$safety" "$ticked" "$hint" "$command"
}

_add_note() {
  TIDY_NOTES+=("$(_check_label "$TIDY_CURRENT_CHECK"): $1")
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

# "kind|rebuild command" for a build-output folder, judged by the project files
# next to it; nothing when it is not build output (a build/ folder with sources).
_build_output_kind() {
  local folder=$1
  local project_directory folder_name
  project_directory=$(dirname "$folder")
  folder_name=$(basename "$folder")

  case $folder_name in
    node_modules)
      if [[ -f $project_directory/package.json ]]; then
        echo "node_modules|npm install / pnpm install / bun install"
      fi
      ;;
    .next)
      if [[ -f $project_directory/package.json ]]; then
        echo "Next.js build|next build"
      fi
      ;;
    target)
      if [[ -f $project_directory/Cargo.toml ]]; then
        echo "Rust target|cargo build"
      elif [[ -f $project_directory/pom.xml ]]; then
        echo "Maven target|mvn package"
      fi
      ;;
    build)
      if compgen -G "$project_directory/build.gradle*" >/dev/null || compgen -G "$project_directory/settings.gradle*" >/dev/null; then
        echo "Gradle build|gradle build"
      elif [[ -f $project_directory/CMakeLists.txt || -f $folder/CMakeCache.txt ]]; then
        echo "CMake build|cmake --build"
      elif [[ -f $project_directory/pubspec.yaml ]]; then
        echo "Flutter build|flutter build"
      fi
      ;;
    .gradle)
      if compgen -G "$project_directory/build.gradle*" >/dev/null || compgen -G "$project_directory/settings.gradle*" >/dev/null; then
        echo "Gradle cache|gradle build"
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
        echo "Dart tool cache|flutter pub get"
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

# One item per build-output folder: ~/Work/shop/node_modules, ~/Work/api/target, …
_scan_projects() {
  local search_paths=() search_path
  while IFS= read -r search_path; do
    search_paths+=("$search_path")
  done < <(_project_search_paths)

  local reference_file
  reference_file=$(mktemp)
  _make_age_reference_file "$reference_file"

  local found_folders=() found_kinds=() found_hints=() found_recent=()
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
      found_recent+=(1)
    else
      found_recent+=(0)
    fi
  done < <(find "${search_paths[@]}" -name .git -prune -o -type d \
    \( -name node_modules -o -name target -o -name build -o -name .gradle -o -name .venv \
       -o -name .zig-cache -o -name zig-out -o -name .dart_tool -o -name .next \) -prune -print0 2>/dev/null)
  rm -f "$reference_file"

  if [[ ${#found_folders[@]} -eq 0 ]]; then
    return
  fi

  # One du for all folders; it prints them in the order given.
  local folder_sizes=() size_line folder_index
  while IFS= read -r size_line; do
    folder_sizes+=("${size_line%%$'\t'*}")
  done < <(du -sk "${found_folders[@]}" 2>/dev/null)

  local age_text ticked
  for ((folder_index = 0; folder_index < ${#found_folders[@]}; folder_index++)); do
    if [[ ${found_recent[folder_index]} == 1 ]]; then
      age_text="changed in the last ${TIDY_OLDER_THAN_DAYS} days"
      ticked=0
    else
      age_text="untouched ${TIDY_OLDER_THAN_DAYS}+ days"
      ticked=1
    fi
    _add_item "$(path_with_tilde "${found_folders[folder_index]}")" "${folder_sizes[folder_index]:-0}" rebuild "$ticked" \
      "${found_kinds[folder_index]}, $age_text · ${found_hints[folder_index]}" "" "${found_folders[folder_index]}"
  done
}

# --- language and package caches -----------------------------------------------

_user_cache_directory() {
  if is_macos; then
    echo "$HOME/Library/Caches"
  else
    echo "$XDG_CACHE_HOME"
  fi
}

_scan_go() {
  _add_command_item "Go build cache" "$(go env GOCACHE 2>/dev/null)" safe 1 "go clean -cache" "go clean -cache"
  _add_command_item "Go module cache" "$(go env GOMODCACHE 2>/dev/null)" rebuild 0 \
    "downloaded again by the next build" "go clean -modcache"
}

_scan_node() {
  if command_exists npm; then
    _add_command_item "npm cache" "$HOME/.npm/_cacache" safe 1 "npm cache clean" "npm cache clean --force"
  fi
  if command_exists pnpm; then
    _add_command_item "pnpm store" "$(pnpm store path 2>/dev/null)" safe 1 \
      "removes packages no project uses (pnpm store prune)" "pnpm store prune"
  fi
  if command_exists yarn; then
    _add_command_item "Yarn cache" "$(yarn cache dir 2>/dev/null)" safe 1 "yarn cache clean" "yarn cache clean"
  fi
}

_scan_bun() {
  _add_command_item "Bun cache" "$HOME/.bun/install/cache" safe 1 "bun pm cache rm" "bun pm cache rm"
}

_scan_python() {
  if command_exists uv; then
    _add_command_item "uv cache" "$(uv cache dir 2>/dev/null)" safe 1 "uv cache clean" "uv cache clean"
  fi
  if command_exists python3; then
    _add_command_item "pip cache" "$(_user_cache_directory)/pip" safe 1 "pip cache purge" "python3 -m pip cache purge"
  fi
}

_scan_java() {
  _add_folder_item "Maven repository" "$HOME/.m2/repository" careful 0 "offline builds need it; downloaded again otherwise"
  _add_folder_item "Gradle caches" "$HOME/.gradle/caches" rebuild 0 "downloaded again by the next build"

  # One item per Gradle version the wrapper downloaded; projects pin their own.
  local distribution
  for distribution in "$HOME"/.gradle/wrapper/dists/*/; do
    if [[ -d $distribution ]]; then
      _add_folder_item "Gradle $(basename "$distribution")" "${distribution%/}" rebuild 0 \
        "downloaded again by a project that uses this version"
    fi
  done
}

_scan_rust() {
  _add_folder_item "Cargo registry cache" "$HOME/.cargo/registry/cache" rebuild 0 "crates downloaded again by the next build"
  _add_folder_item "Cargo registry sources" "$HOME/.cargo/registry/src" safe 1 "unpacked again from the registry cache"
  _add_folder_item "Cargo git checkouts" "$HOME/.cargo/git" rebuild 0 "fetched again by the next build"

  if ! command_exists rustup; then
    return
  fi
  local default_toolchain toolchain_name
  default_toolchain=$(rustup default 2>/dev/null | awk '{ print $1 }')
  while IFS= read -r toolchain_name; do
    if [[ -z $toolchain_name || $toolchain_name == "$default_toolchain" ]]; then
      continue
    fi
    _add_item "toolchain $toolchain_name" "$(_size_in_kb "$HOME/.rustup/toolchains/$toolchain_name")" careful 0 \
      "not the default toolchain" "rustup toolchain uninstall $toolchain_name"
  done < <(rustup toolchain list 2>/dev/null | awk '{ print $1 }')
}

_scan_mise() {
  _add_command_item "mise downloads" "$(mise cache path 2>/dev/null)" safe 1 "mise cache clear" "mise cache clear"

  # Never ticked: a version installed by hand (not through a config) shows up here too.
  local tool_version
  while IFS= read -r tool_version; do
    if [[ -n $tool_version ]]; then
      _add_item "$tool_version" "$(_size_in_kb "$XDG_DATA_HOME/mise/installs/${tool_version%@*}/${tool_version#*@}")" careful 0 \
        "no mise config uses it" "mise uninstall $tool_version"
    fi
  done < <(mise prune --dry-run 2>&1 | grep -o 'mise [^ ]* is prunable' | awk '{ print $2 }' | sort -u || true)
}

# What `brew cleanup` would free: old versions and downloads. Package folders
# with files owned by root (left by running a tool with sudo) make brew cleanup
# fail on them, so their ownership is fixed first (one password prompt).
_scan_homebrew() {
  local cellar root_owned_kegs=() keg_path
  cellar=$(brew --cellar 2>/dev/null)
  if [[ -d $cellar ]]; then
    while IFS= read -r keg_path; do
      root_owned_kegs+=("$keg_path")
    done < <(find "$cellar" ! -user "$(id -un)" 2>/dev/null | sed -E "s|^($cellar/[^/]+/[^/]+).*|\1|" | sort -u)
  fi

  local cleanup_command="brew cleanup --prune=all" hint="brew cleanup"
  if [[ ${#root_owned_kegs[@]} -gt 0 ]]; then
    local quoted_kegs keg_name keg_names=()
    printf -v quoted_kegs "'%s' " "${root_owned_kegs[@]}"
    cleanup_command="sudo chown -R \"\$(id -un)\" $quoted_kegs&& $cleanup_command"
    for keg_path in "${root_owned_kegs[@]}"; do
      keg_name=${keg_path#"$cellar"/}
      keg_names+=("${keg_name/\// }")
    done
    hint="brew cleanup; first gives back files a sudo run left owned by root in: ${keg_names[*]} (asks for your password)"
  fi

  local cleanup_estimate
  cleanup_estimate=$(brew cleanup --prune=all -n 2>/dev/null | sed -n 's/.*free approximately \([0-9.]*[KMGT]*B\).*/\1/p' | tail -n 1)
  if [[ -n $cleanup_estimate ]]; then
    _add_item "old versions and downloads" "$(_size_text_to_kb "$cleanup_estimate")" safe 1 "$hint" "$cleanup_command"
  elif [[ ${#root_owned_kegs[@]} -gt 0 ]]; then
    _add_item "old versions brew couldn't remove" "$(_size_in_kb "${root_owned_kegs[@]}")" safe 1 "$hint" "$cleanup_command"
  fi
}

# --- editors and IDEs ----------------------------------------------------------

_jetbrains_cache_directory() {
  if is_macos; then
    echo "$HOME/Library/Caches/JetBrains"
  else
    echo "$XDG_CACHE_HOME/JetBrains"
  fi
}

# Newest version of a JetBrains product among folder names like GoLand2025.2.
_newest_jetbrains_version() {
  local product=$1 directory=$2
  find "$directory" -mindepth 1 -maxdepth 1 -type d -name "${product}20[0-9][0-9].[0-9]" -exec basename {} \; 2>/dev/null \
    | sed "s/^$product//" | sort -V | tail -n 1
}

# Caches, logs and settings per IDE version: older versions' caches and logs are
# safe (ticked), the current version's caches are rebuilt (slow first start),
# older versions' settings are careful (kept for migrating).
_scan_jetbrains() {
  local cache_directory logs_directory settings_directory
  cache_directory=$(_jetbrains_cache_directory)
  if is_macos; then
    logs_directory="$HOME/Library/Logs/JetBrains"
    settings_directory="$HOME/Library/Application Support/JetBrains"
  else
    logs_directory=""
    settings_directory="$XDG_CONFIG_HOME/JetBrains"
  fi

  local folder folder_name product version newest_version
  for folder in "$cache_directory"/*/; do
    folder=${folder%/}
    folder_name=$(basename "$folder")
    if [[ $folder_name =~ ^([A-Za-z]+)(20[0-9][0-9]\.[0-9])$ ]]; then
      product=${BASH_REMATCH[1]}
      version=${BASH_REMATCH[2]}
      newest_version=$(_newest_jetbrains_version "$product" "$cache_directory")
      if [[ $version == "$newest_version" ]]; then
        _add_folder_item "$folder_name caches" "$folder" rebuild 0 "current version; rebuilt on next start (slow)"
      else
        _add_folder_item "$folder_name caches" "$folder" safe 1 "older version (newest: $product$newest_version)"
      fi
    elif [[ $folder_name == Toolbox ]]; then
      # Toolbox keeps a full copy of each IDE's previous version to roll back to.
      local rollback_copy
      for rollback_copy in "$folder"/backup/*/; do
        rollback_copy=${rollback_copy%/}
        if [[ -d $rollback_copy ]]; then
          _add_folder_item "Toolbox rollback copy $(basename "$rollback_copy" | sed -E 's/-[0-9]+$//')" "$rollback_copy" safe 1 \
            "a previous IDE version, kept only to roll back to it"
        fi
      done
    elif [[ -d $folder ]]; then
      _add_folder_item "$folder_name caches" "$folder" rebuild 0 "rebuilt when the tool starts"
    fi
  done

  if [[ -n $logs_directory && -d $logs_directory ]]; then
    for folder in "$logs_directory"/*/; do
      folder=${folder%/}
      _add_folder_item "$(basename "$folder") logs" "$folder" safe 1 "IDE logs"
    done
  fi

  # Settings of versions older than the newest one of the same product.
  for folder in "$settings_directory"/*/; do
    folder=${folder%/}
    folder_name=$(basename "$folder")
    if [[ $folder_name =~ ^([A-Za-z]+)(20[0-9][0-9]\.[0-9])(-backup)?$ ]]; then
      product=${BASH_REMATCH[1]}
      version=${BASH_REMATCH[2]}
      newest_version=$(_newest_jetbrains_version "$product" "$settings_directory")
      if [[ $version != "$newest_version" || -n ${BASH_REMATCH[3]} ]]; then
        _add_folder_item "$folder_name settings" "$folder" careful 0 \
          "settings and plugins of an older version (newest: $product$newest_version)"
      fi
    fi
  done
}

_vscode_data_directory() {
  if is_macos; then
    echo "$HOME/Library/Application Support/Code"
  else
    echo "$XDG_CONFIG_HOME/Code"
  fi
}

_scan_vscode() {
  local data_directory folder_name
  data_directory=$(_vscode_data_directory)
  for folder_name in Cache CachedData CachedExtensionVSIXs "Code Cache" GPUCache "Service Worker/CacheStorage" logs; do
    _add_folder_item "VS Code $folder_name" "$data_directory/$folder_name" safe 1 "VS Code recreates it"
  done
}

_scan_neovim() {
  _add_folder_item "Neovim cache" "$XDG_CACHE_HOME/nvim" safe 1 "plugins recreate it"
  _add_folder_item "Neovim logs" "$XDG_STATE_HOME/nvim/log" safe 1 "log files"
  _add_folder_item "LSP log" "$XDG_STATE_HOME/nvim/lsp.log" safe 1 "log file"

  # Mason packages: reinstalled automatically while a config still needs them.
  local package_directory
  for package_directory in "$XDG_DATA_HOME"/nvim/mason/packages/*/; do
    package_directory=${package_directory%/}
    if [[ -d $package_directory ]]; then
      _add_folder_item "Mason $(basename "$package_directory")" "$package_directory" careful 0 \
        "Mason reinstalls it when a config needs it"
    fi
  done
}

# --- TeX Live, Flutter, Android, Xcode -----------------------------------------

_scan_texlive() {
  local year_directories=() year_directory newest_year
  for year_directory in /usr/local/texlive/20*/; do
    if [[ -d $year_directory ]]; then
      year_directories+=("${year_directory%/}")
    fi
  done
  newest_year=$(printf '%s\n' "${year_directories[@]}" | sort | tail -n 1)

  for year_directory in "${year_directories[@]}"; do
    if [[ $year_directory == "$newest_year" ]]; then
      _add_command_item "TeX Live $(basename "$year_directory") update backups" "$year_directory/tlpkg/backups" safe 1 \
        "copies tlmgr keeps for rolling back updates (asks for your password)" \
        "sudo find '$year_directory/tlpkg/backups' -mindepth 1 -delete"
    else
      _add_command_item "TeX Live $(basename "$year_directory")" "$year_directory" careful 0 \
        "an older TeX Live year (newest: $(basename "$newest_year")); asks for your password" \
        "sudo rm -rf '$year_directory'"
    fi
  done
}

_scan_flutter() {
  _add_command_item "pub cache" "$HOME/.pub-cache" rebuild 0 "downloaded again by flutter pub get" "dart pub cache clean --force"
}

_android_sdk_directory() {
  if [[ -n ${ANDROID_HOME:-} ]]; then
    echo "$ANDROID_HOME"
  elif is_macos; then
    echo "$HOME/Library/Android/sdk"
  else
    echo "$HOME/Android/Sdk"
  fi
}

_scan_android() {
  local sdk_directory image_directory
  sdk_directory=$(_android_sdk_directory)

  # system-images/<api>/<variant>/<abi>
  for image_directory in "$sdk_directory"/system-images/*/*/*/; do
    image_directory=${image_directory%/}
    if [[ -d $image_directory ]]; then
      _add_folder_item "image ${image_directory#"$sdk_directory"/system-images/}" "$image_directory" careful 0 \
        "emulators built on it stop working; reinstall from Android Studio"
    fi
  done

  local emulator_directory emulator_name
  for emulator_directory in "$HOME"/.android/avd/*.avd; do
    if [[ -d $emulator_directory ]]; then
      emulator_name=$(basename "$emulator_directory" .avd)
      _add_item "emulator $emulator_name" "$(_size_in_kb "$emulator_directory")" careful 0 \
        "its apps and data are lost" "" "$emulator_directory"$'\n'"$HOME/.android/avd/$emulator_name.ini"
    fi
  done

  # Every build-tools / NDK version but the newest.
  local tool_family newest_version version_directory
  for tool_family in build-tools ndk; do
    if [[ ! -d $sdk_directory/$tool_family ]]; then
      continue
    fi
    newest_version=$(find "$sdk_directory/$tool_family" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort -V | tail -n 1)
    for version_directory in "$sdk_directory/$tool_family"/*/; do
      version_directory=${version_directory%/}
      if [[ $(basename "$version_directory") != "$newest_version" ]]; then
        _add_folder_item "$tool_family $(basename "$version_directory")" "$version_directory" rebuild 0 \
          "older than $newest_version; Gradle downloads it again if a project asks for it"
      fi
    done
  done
}

_scan_xcode() {
  local developer_directory="$HOME/Library/Developer"
  _add_folder_item "Xcode DerivedData" "$developer_directory/Xcode/DerivedData" safe 1 "Xcode rebuilds it"
  _add_folder_item "Xcode archives" "$developer_directory/Xcode/Archives" careful 0 "builds you archived for release"

  local support_directory
  for support_directory in "$developer_directory"/Xcode/*DeviceSupport/*/; do
    support_directory=${support_directory%/}
    if [[ -d $support_directory ]]; then
      _add_folder_item "device support $(basename "$support_directory")" "$support_directory" safe 1 \
        "copied again when that device connects"
    fi
  done

  if ! command_exists xcrun || ! command_exists jq; then
    return
  fi

  # Simulators: unavailable ones (their iOS version is gone) together, the others one by one.
  local simulators_json unavailable_folders=() availability device_id device_name runtime_name
  if ! simulators_json=$(xcrun simctl list devices -j 2>/dev/null); then
    return
  fi
  while IFS=$'\t' read -r availability device_id device_name runtime_name; do
    if [[ $availability == false ]]; then
      unavailable_folders+=("$developer_directory/CoreSimulator/Devices/$device_id")
    else
      _add_item "simulator $device_name ($runtime_name)" "$(_size_in_kb "$developer_directory/CoreSimulator/Devices/$device_id")" careful 0 \
        "its apps and data are lost" "xcrun simctl delete $device_id"
    fi
  done < <(printf '%s' "$simulators_json" | jq -r '.devices | to_entries[] | .key as $runtime | .value[] |
    [(.isAvailable | tostring), .udid, .name, ($runtime | sub(".*SimRuntime\\."; "") | gsub("-"; " "))] | @tsv')

  if [[ ${#unavailable_folders[@]} -gt 0 ]]; then
    _add_item "${#unavailable_folders[@]} unavailable simulators" "$(_size_in_kb "${unavailable_folders[@]}")" safe 1 \
      "their iOS version is no longer installed" "xcrun simctl delete unavailable"
  fi
}

# --- Docker, logs, backups, system ---------------------------------------------

_scan_docker() {
  if ! docker info >/dev/null 2>&1; then
    local disk_image="$HOME/Library/Containers/com.docker.docker/Data/vms"
    if [[ -d $disk_image ]]; then
      _add_note "not running; its disk image uses $(_human_size "$(_size_in_kb "$disk_image")"). Start Docker Desktop, then run: $DOTFILES_COMMAND tidy docker"
    else
      _add_note "not running; start it, then run: $DOTFILES_COMMAND tidy docker"
    fi
    return
  fi

  local type_and_size docker_type reclaimable_kb
  while IFS= read -r type_and_size; do
    docker_type=${type_and_size%%|*}
    reclaimable_kb=$(_size_text_to_kb "${type_and_size#*|}")
    case $docker_type in
      "Build Cache")
        _add_item "build cache" "$reclaimable_kb" safe 1 "docker builder prune" "docker builder prune -af"
        ;;
      Images)
        _add_item "unused images" "$reclaimable_kb" rebuild 0 "pulled again when needed" "docker image prune -af"
        ;;
      Containers)
        _add_item "stopped containers" "$reclaimable_kb" careful 0 "their changes are lost" "docker container prune -f"
        ;;
      "Local Volumes")
        _add_item "unused volumes" "$reclaimable_kb" careful 0 "databases and other data in volumes are lost" "docker volume prune -af"
        ;;
    esac
  done < <(docker system df --format '{{.Type}}|{{.Reclaimable}}' 2>/dev/null)
}

_scan_logs() {
  if is_macos; then
    local log_directory
    for log_directory in "$HOME"/Library/Logs/*/; do
      log_directory=${log_directory%/}
      if [[ $(basename "$log_directory") == JetBrains ]]; then
        continue                              # the JetBrains check covers these
      fi
      _add_folder_item "$(basename "$log_directory") logs" "$log_directory" safe 1 "application logs"
    done
    return
  fi

  local journal_usage
  journal_usage=$(journalctl --disk-usage 2>/dev/null | grep -o '[0-9.]*[KMGT]' | head -n 1)
  if [[ -n $journal_usage ]]; then
    _add_item "system journal" "$(_size_text_to_kb "$journal_usage")" safe 1 \
      "keeps the last two weeks (asks for your password)" "sudo journalctl --vacuum-time=14d"
  fi
}

_scan_backups() {
  local snapshot_directory
  for snapshot_directory in "$HOME"/.dotfiles-backup/*/; do
    snapshot_directory=${snapshot_directory%/}
    if [[ -d $snapshot_directory ]]; then
      _add_folder_item "snapshot $(basename "$snapshot_directory")" "$snapshot_directory" careful 0 \
        "$DOTFILES_COMMAND restore $(basename "$snapshot_directory") can bring it back until deleted"
    fi
  done
}

# Installed size of Arch packages, in KB.
_pacman_installed_size_kb() {
  local size_text total_kb=0
  while IFS= read -r size_text; do
    total_kb=$((total_kb + $(_size_text_to_kb "$size_text")))
  done < <(pacman -Qi "$@" 2>/dev/null | awk -F': ' '/^Installed Size/ { print $2 }')
  echo "$total_kb"
}

_scan_system() {
  case $DOTFILES_OS in
    arch)
      _add_command_item "pacman package cache" /var/cache/pacman/pkg safe 1 \
        "keeps the installed versions (asks for your password)" "sudo pacman -Sc --noconfirm"
      local orphaned_packages=() package_name
      while IFS= read -r package_name; do
        orphaned_packages+=("$package_name")
      done < <(pacman -Qdtq 2>/dev/null)
      if [[ ${#orphaned_packages[@]} -gt 0 ]]; then
        _add_item "orphaned packages" "$(_pacman_installed_size_kb "${orphaned_packages[@]}")" careful 0 \
          "installed as dependencies, needed by nothing: ${orphaned_packages[*]}" "sudo pacman -Rns --noconfirm ${orphaned_packages[*]}"
      fi
      ;;
    fedora)
      _add_command_item "dnf cache" /var/cache/dnf safe 1 "dnf clean all (asks for your password)" "sudo dnf clean all"
      local old_kernels
      old_kernels=$(dnf repoquery --installonly --latest-limit=-1 -q 2>/dev/null | tr '\n' ' ')
      if [[ -n $old_kernels ]]; then
        _add_item "old kernels" "$(_size_in_kb /lib/modules)" careful 0 \
          "keeps the running and newest kernel: $old_kernels" "sudo dnf remove -y $old_kernels"
      fi
      ;;
    debian)
      _add_command_item "apt package cache" /var/cache/apt/archives safe 1 "apt-get clean (asks for your password)" "sudo apt-get clean"
      ;;
  esac

  _add_command_item "crash dumps" /var/lib/systemd/coredump safe 1 \
    "asks for your password" "sudo find /var/lib/systemd/coredump -mindepth 1 -delete"
  _add_folder_item "thumbnails" "$XDG_CACHE_HOME/thumbnails" safe 1 "file manager thumbnails, made again when needed"
  if command_exists balooctl6; then
    _add_command_item "KDE file index (Baloo)" "$XDG_DATA_HOME/baloo" rebuild 0 "Plasma rebuilds the search index" "balooctl6 purge"
  fi
  if [[ -d $XDG_DATA_HOME/Trash/files ]]; then
    _add_item "Trash" "$(_size_in_kb "$XDG_DATA_HOME/Trash/files")" careful 0 "empties the Trash" "" \
      "$XDG_DATA_HOME/Trash/files"$'\n'"$XDG_DATA_HOME/Trash/info"$'\n'
  fi
}

# --- choosing checks -----------------------------------------------------------

# The checks to run: named on the command line, all (with -y or without a
# terminal), or picked in a checklist that starts with your last choice.
_choose_checks() {
  CHOSEN_CHECKS=()
  local check_id
  if [[ ${#TIDY_REQUESTED_CHECKS[@]} -gt 0 ]]; then
    for check_id in "${TIDY_REQUESTED_CHECKS[@]}"; do
      if _check_is_available "$check_id"; then
        CHOSEN_CHECKS+=("$check_id")
      else
        print_warning "$check_id: nothing to check on this machine, skipped"
      fi
    done
    return
  fi

  local available_checks=()
  for check_id in "${TIDY_CHECK_IDS[@]}"; do
    if _check_is_available "$check_id"; then
      available_checks+=("$check_id")
    fi
  done

  if [[ $ASSUME_YES == 1 || ! -t 0 || ! -t 1 ]]; then
    CHOSEN_CHECKS=("${available_checks[@]}")
    return
  fi

  local saved_checks=""
  if [[ -f $TIDY_SAVED_CHECKS_FILE ]]; then
    saved_checks=" $(<"$TIDY_SAVED_CHECKS_FILE") "
  fi
  CHECKLIST_LABELS=()
  CHECKLIST_DESCRIPTIONS=()
  CHECKLIST_SELECTED=()
  for check_id in "${available_checks[@]}"; do
    CHECKLIST_LABELS+=("$(_check_label "$check_id")")
    CHECKLIST_DESCRIPTIONS+=("$(_check_description "$check_id")")
    if [[ -z $saved_checks || $saved_checks == *" $check_id "* ]]; then
      CHECKLIST_SELECTED+=(1)
    else
      CHECKLIST_SELECTED+=(0)
    fi
  done
  choose_with_checklist "What should tidy look at?" "enter scan"

  local check_index
  for ((check_index = 0; check_index < ${#available_checks[@]}; check_index++)); do
    if [[ ${CHECKLIST_SELECTED[check_index]} == 1 ]]; then
      CHOSEN_CHECKS+=("${available_checks[check_index]}")
    fi
  done
  if [[ ${#CHOSEN_CHECKS[@]} -gt 0 ]]; then
    mkdir -p "$(dirname "$TIDY_SAVED_CHECKS_FILE")"
    echo "${CHOSEN_CHECKS[*]}" >"$TIDY_SAVED_CHECKS_FILE"
  fi
}

# --- report --------------------------------------------------------------------

# Item indexes of one check, largest first.
_items_of_check() {
  local check_id=$1 item_index
  for ((item_index = 0; item_index < ${#TIDY_ITEM_LABELS[@]}; item_index++)); do
    if [[ ${TIDY_ITEM_CHECKS[item_index]} == "$check_id" ]]; then
      echo "${TIDY_ITEM_SIZES_KB[item_index]} $item_index"
    fi
  done | sort -k1,1nr | awk '{ print $2 }'
}

_safety_text() {
  case $1 in
    safe)    printf '%ssafe%s   ' "$COLOUR_GREEN" "$COLOUR_RESET" ;;
    rebuild) printf '%srebuild%s' "$COLOUR_YELLOW" "$COLOUR_RESET" ;;
    careful) printf '%scareful%s' "$COLOUR_RED" "$COLOUR_RESET" ;;
  esac
}

# One line per check (item count, size, what starts ticked); with --report
# also every item.
_print_report() {
  local check_id item_index check_kb check_ticked_kb item_count total_kb=0 total_ticked_kb=0
  printf '\n%sFound%s\n' "$COLOUR_BOLD" "$COLOUR_RESET"
  for check_id in "${CHOSEN_CHECKS[@]}"; do
    check_kb=0
    check_ticked_kb=0
    item_count=0
    while IFS= read -r item_index; do
      if [[ -z $item_index ]]; then
        continue
      fi
      item_count=$((item_count + 1))
      check_kb=$((check_kb + TIDY_ITEM_SIZES_KB[item_index]))
      if [[ ${TIDY_ITEM_TICKED[item_index]} == 1 ]]; then
        check_ticked_kb=$((check_ticked_kb + TIDY_ITEM_SIZES_KB[item_index]))
      fi
    done < <(_items_of_check "$check_id")

    if (( item_count == 0 )); then
      printf '  %-20s %s\n' "$(_check_label "$check_id")" "$(dimmed "nothing over 1 MB")"
      continue
    fi
    printf '  %-20s %9s  %s\n' "$(_check_label "$check_id")" "$(_human_size "$check_kb")" \
      "$(dimmed "$item_count $(_plural "$item_count" item items) · $(_human_size "$check_ticked_kb") ticked by default")"
    total_kb=$((total_kb + check_kb))
    total_ticked_kb=$((total_ticked_kb + check_ticked_kb))

    if [[ $TIDY_REPORT_ONLY == 1 ]]; then
      while IFS= read -r item_index; do
        if [[ -z $item_index ]]; then
          continue
        fi
        printf '      %9s  %s  %s  %s\n' "$(_human_size "${TIDY_ITEM_SIZES_KB[item_index]}")" \
          "$(_safety_text "${TIDY_ITEM_SAFETY[item_index]}")" "${TIDY_ITEM_LABELS[item_index]}" \
          "$(dimmed "${TIDY_ITEM_HINTS[item_index]}")"
      done < <(_items_of_check "$check_id")
    fi
  done

  local note
  for note in "${TIDY_NOTES[@]+"${TIDY_NOTES[@]}"}"; do
    print_warning "$note"
  done
  printf '\n%sReclaimable: %s%s  (ticked by default: %s)\n' \
    "$COLOUR_BOLD" "$(_human_size "$total_kb")" "$COLOUR_RESET" "$(_human_size "$total_ticked_kb")"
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
  print_section "$(_check_label "${TIDY_ITEM_CHECKS[item_index]}"): ${TIDY_ITEM_LABELS[item_index]}  $(dimmed "$(_human_size "${TIDY_ITEM_SIZES_KB[item_index]}")")"

  if [[ -n ${TIDY_ITEM_COMMANDS[item_index]} ]]; then
    if [[ $DRY_RUN == 1 ]]; then
      printf '  %s[dry-run]%s %s\n' "$COLOUR_YELLOW" "$COLOUR_RESET" "${TIDY_ITEM_COMMANDS[item_index]}"
    elif ! eval "${TIDY_ITEM_COMMANDS[item_index]}"; then
      print_warning "${TIDY_ITEM_LABELS[item_index]}: the cleanup command reported errors (see above); what it could remove is gone"
    fi
    return
  fi

  local path
  while IFS= read -r path; do
    if [[ -n $path && ( -e $path || -L $path ) ]]; then
      run rm -rf -- "$path"
    fi
  done <<<"${TIDY_ITEM_FOLDERS[item_index]}"
}

# One checklist per check with items; fills CHOSEN_ITEMS.
_choose_items() {
  CHOSEN_ITEMS=()
  local checks_with_items=() check_id
  for check_id in "${CHOSEN_CHECKS[@]}"; do
    if [[ -n $(_items_of_check "$check_id") ]]; then
      checks_with_items+=("$check_id")
    fi
  done

  local step_number=0 item_index row_number check_items=()
  for check_id in "${checks_with_items[@]+"${checks_with_items[@]}"}"; do
    step_number=$((step_number + 1))
    check_items=()
    while IFS= read -r item_index; do
      check_items+=("$item_index")
    done < <(_items_of_check "$check_id")

    CHECKLIST_LABELS=()
    CHECKLIST_DESCRIPTIONS=()
    CHECKLIST_SELECTED=()
    for item_index in "${check_items[@]}"; do
      CHECKLIST_LABELS+=("${TIDY_ITEM_LABELS[item_index]}")
      CHECKLIST_DESCRIPTIONS+=("$(_human_size "${TIDY_ITEM_SIZES_KB[item_index]}") · ${TIDY_ITEM_SAFETY[item_index]} · ${TIDY_ITEM_HINTS[item_index]}")
      CHECKLIST_SELECTED+=("${TIDY_ITEM_TICKED[item_index]}")
    done
    if [[ $ASSUME_YES != 1 ]]; then
      choose_with_checklist "[$step_number/${#checks_with_items[@]}] $(_check_label "$check_id"): what to remove" "enter next"
    fi

    for ((row_number = 0; row_number < ${#check_items[@]}; row_number++)); do
      if [[ ${CHECKLIST_SELECTED[row_number]} == 1 ]]; then
        CHOSEN_ITEMS+=("${check_items[row_number]}")
      fi
    done
  done
}

tidy() {
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  if is_linux; then
    export MISE_ENV=linux
  fi

  _choose_checks
  if [[ ${#CHOSEN_CHECKS[@]} -eq 0 ]]; then
    print_info "nothing selected, nothing checked"
    return 0
  fi

  local check_id started_at
  for check_id in "${CHOSEN_CHECKS[@]}"; do
    TIDY_CURRENT_CHECK=$check_id
    started_at=$SECONDS
    printf '  %s %s' "$(dimmed "checking")" "$(_check_label "$check_id")…"
    "_scan_$check_id"
    printf ' %s\n' "$(dimmed "$(format_duration $((SECONDS - started_at)))")"
  done

  _print_report
  if [[ $TIDY_BIG_FILES == 1 ]]; then
    _print_big_files
  fi
  if [[ $TIDY_REPORT_ONLY == 1 || ${#TIDY_ITEM_LABELS[@]} -eq 0 ]]; then
    return 0
  fi
  if [[ $ASSUME_YES != 1 && ( ! -t 0 || ! -t 1 ) ]]; then
    print_info "run $DOTFILES_COMMAND tidy in a terminal to choose, or add -y to remove what is ticked by default"
    return 0
  fi

  _choose_items
  if [[ ${#CHOSEN_ITEMS[@]} -eq 0 ]]; then
    print_info "nothing selected, nothing removed"
    return 0
  fi

  local item_index chosen_kb=0
  for item_index in "${CHOSEN_ITEMS[@]}"; do
    chosen_kb=$((chosen_kb + TIDY_ITEM_SIZES_KB[item_index]))
  done
  if [[ $DRY_RUN != 1 ]] && ! confirm "Remove ${#CHOSEN_ITEMS[@]} items (about $(_human_size "$chosen_kb"))?"; then
    print_info "nothing removed"
    return 0
  fi

  local free_before_kb free_after_kb
  free_before_kb=$(_free_space_kb)
  for item_index in "${CHOSEN_ITEMS[@]}"; do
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
