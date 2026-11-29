# shellcheck shell=bash
# Docker Engine from Docker's own repositories (Linux) or Docker Desktop (macOS).

install_docker() {
  case $DOTFILES_OS in
    macos)
      # docker-desktop is in the Brewfile; nothing else to do.
      if [[ -d /Applications/Docker.app ]]; then
        print_success "Docker Desktop $(defaults read /Applications/Docker.app/Contents/Info CFBundleShortVersionString 2>/dev/null)"
        set_step_summary "Docker Desktop (Homebrew cask)"
      else
        print_warning "Docker Desktop missing — run the packages step"
        set_step_summary "Docker Desktop missing"
      fi
      return
      ;;
    arch)
      # docker, docker-compose, docker-buildx are in packages/arch.txt
      ;;
    fedora)
      _add_docker_repository_fedora
      ;;
    debian)
      _add_docker_repository_debian
      ;;
  esac

  _configure_docker_linux
}

_add_docker_repository_fedora() {
  if [[ ! -f /etc/yum.repos.d/docker-ce.repo ]]; then
    local repository_url=https://download.docker.com/linux/fedora/docker-ce.repo
    if dnf --version 2>/dev/null | grep -q '^dnf5'; then
      run_as_root dnf -y config-manager addrepo --from-repofile="$repository_url"
    else
      run_as_root dnf -y config-manager --add-repo "$repository_url"
    fi
  fi

  run_as_root dnf -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}

_add_docker_repository_debian() {
  local ID="" VERSION_CODENAME="" UBUNTU_CODENAME=""
  # shellcheck disable=SC1091
  . /etc/os-release

  local distribution=debian codename=$VERSION_CODENAME
  if [[ $ID == ubuntu || -n $UBUNTU_CODENAME ]]; then
    distribution=ubuntu
    codename=${UBUNTU_CODENAME:-$VERSION_CODENAME}
  fi

  if [[ ! -f /etc/apt/sources.list.d/docker.list ]]; then
    run_as_root install -d -m 0755 /etc/apt/keyrings
    download_file "https://download.docker.com/linux/$distribution/gpg" /tmp/docker.asc
    run_as_root install -m 0644 /tmp/docker.asc /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/$distribution $codename stable" \
      | write_root_file /etc/apt/sources.list.d/docker.list
    run_as_root apt-get update -qq
  fi

  run_as_root apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}

_configure_docker_linux() {
  local source_file="$DOTFILES/system/docker/daemon.json" target_file=/etc/docker/daemon.json
  if ! cmp -s "$source_file" "$target_file" 2>/dev/null; then
    run_as_root install -d -m 0755 /etc/docker
    if [[ -f $target_file ]]; then
      run_as_root cp "$target_file" "$target_file.bak.$(date +%Y%m%d%H%M%S)"
    fi
    run_as_root install -m 0644 "$source_file" "$target_file"
    print_success "installed $target_file"
  fi

  if [[ -d /run/systemd/system ]]; then
    run_as_root systemctl enable --now containerd.service docker.service
  else
    print_warning "systemd not running (container?) — skipped enabling docker.service"
  fi

  if [[ $EUID -ne 0 ]] && ! id -nG "$USER" | grep -qw docker; then
    run_as_root usermod -aG docker "$USER"
    print_warning "added $USER to the docker group — log out and back in for it to apply"
  fi

  print_success "docker configured"
  set_step_summary "Docker Engine $(docker --version 2>/dev/null | awk '{ print $3 }' | tr -d ',') + compose + buildx"
}
