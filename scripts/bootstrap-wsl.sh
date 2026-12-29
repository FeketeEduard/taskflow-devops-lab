#!/usr/bin/env bash
# One-time workstation setup for Ubuntu 24.04 on WSL2 (also works on plain Ubuntu).
#
#   bash scripts/bootstrap-wsl.sh
#
# Installs the DevOps toolbox used in the labs. Safe to re-run: anything already
# installed is skipped ("idempotent" - a word you will hear a lot in this job).
#
# Bash lessons in this file:
#   set -euo pipefail   stop on errors, unset variables and failed pipes
#   functions           one job each, named like verbs
#   command -v          the portable way to ask "is this installed?"
#   trap                clean up temp files even when something fails
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

HELM_VERSION="v4.3.3"
BIN_DIR="$HOME/.local/bin"
export BIN_DIR

have() { command -v "$1" >/dev/null 2>&1; }

check_platform() {
  [[ "$(uname -s)" == "Linux" ]] || die "run this inside WSL2/Ubuntu, not on Windows directly"
  [[ "$(uname -m)" == "x86_64" ]] || die "this script expects an x86_64 machine"
  if grep -qi microsoft /proc/version 2>/dev/null; then
    ok "running inside WSL2"
  fi
  mkdir -p "$BIN_DIR"
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
      warn "$BIN_DIR is not on your PATH - adding it to ~/.bashrc"
      echo "export PATH=\"$BIN_DIR:\$PATH\"" >>"$HOME/.bashrc"
      export PATH="$BIN_DIR:$PATH"
      ;;
  esac
}

apt_base() {
  info "apt: base packages"
  sudo apt-get update -qq
  sudo apt-get install -y -qq ca-certificates curl gnupg unzip jq make git \
    python3 python3-venv python3-pip pipx shellcheck postgresql-client bash-completion >/dev/null
  ok "base packages"
}

# Adds a vendor's apt repository the recommended way: their signing key goes
# to /etc/apt/keyrings and the repo is only trusted for packages signed with it.
add_apt_repo() {
  local name="$1" key_url="$2" repo_line="$3"
  local keyring="/etc/apt/keyrings/$name.gpg"
  sudo install -d -m 0755 /etc/apt/keyrings
  if [[ ! -f "$keyring" ]]; then
    curl -fsSL "$key_url" | sudo gpg --dearmor -o "$keyring"
    sudo chmod a+r "$keyring"
  fi
  echo "${repo_line//KEYRING/$keyring}" | sudo tee "/etc/apt/sources.list.d/$name.list" >/dev/null
}

install_terraform() {
  have terraform && { ok "terraform $(terraform version | head -1)"; return; }
  info "terraform (HashiCorp apt repo)"
  add_apt_repo hashicorp https://apt.releases.hashicorp.com/gpg \
    "deb [signed-by=KEYRING] https://apt.releases.hashicorp.com $(. /etc/os-release && echo "$VERSION_CODENAME") main"
  sudo apt-get update -qq && sudo apt-get install -y -qq terraform >/dev/null
  ok "terraform installed"
}

install_gcloud() {
  have gcloud && { ok "gcloud $(gcloud version 2>/dev/null | head -1)"; return; }
  info "gcloud CLI + GKE auth plugin (Google apt repo)"
  add_apt_repo google-cloud https://packages.cloud.google.com/apt/doc/apt-key.gpg \
    "deb [signed-by=KEYRING] https://packages.cloud.google.com/apt cloud-sdk main"
  sudo apt-get update -qq
  sudo apt-get install -y -qq google-cloud-cli google-cloud-cli-gke-gcloud-auth-plugin >/dev/null
  ok "gcloud installed"
}

install_gh() {
  have gh && { ok "$(gh --version | head -1)"; return; }
  info "GitHub CLI (GitHub apt repo)"
  add_apt_repo githubcli https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    "deb [arch=$(dpkg --print-architecture) signed-by=KEYRING] https://cli.github.com/packages stable main"
  sudo apt-get update -qq && sudo apt-get install -y -qq gh >/dev/null
  ok "gh installed"
}

install_kubectl() {
  have kubectl && { ok "kubectl $(kubectl version --client 2>/dev/null | head -1)"; return; }
  info "kubectl (official binary + sha256 check)"
  local version tmp
  version="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  curl -fsSL -o "$tmp/kubectl" "https://dl.k8s.io/release/$version/bin/linux/amd64/kubectl"
  curl -fsSL -o "$tmp/kubectl.sha256" "https://dl.k8s.io/release/$version/bin/linux/amd64/kubectl.sha256"
  echo "$(cat "$tmp/kubectl.sha256")  $tmp/kubectl" | sha256sum --check --quiet -
  install -m 0755 "$tmp/kubectl" "$BIN_DIR/kubectl"
  ok "kubectl $version"
}

install_helm() {
  have helm && { ok "helm $(helm version --short)"; return; }
  info "helm $HELM_VERSION (official tarball + sha256 check)"
  local tmp file="helm-$HELM_VERSION-linux-amd64.tar.gz"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  curl -fsSL -o "$tmp/$file" "https://get.helm.sh/$file"
  curl -fsSL -o "$tmp/$file.sha256sum" "https://get.helm.sh/$file.sha256sum"
  (cd "$tmp" && sha256sum --check --quiet "$file.sha256sum")
  tar -xzf "$tmp/$file" -C "$tmp" linux-amd64/helm
  install -m 0755 "$tmp/linux-amd64/helm" "$BIN_DIR/helm"
  ok "helm $HELM_VERSION"
}

install_pinned_binaries() {
  info "pinned binaries (same versions as CI)"
  local wanted=()
  for tool in kind kustomize k6 k9s trivy hadolint gitleaks actionlint kubeconform tflint; do
    have "$tool" || wanted+=("$tool")
  done
  if ((${#wanted[@]})); then
    "$SCRIPT_DIR/ci/install-tools.sh" "${wanted[@]}"
  fi
  ok "kind kustomize k6 k9s trivy hadolint gitleaks actionlint kubeconform tflint"
}

install_python_tools() {
  info "Python CLI tools via pipx (each in its own isolated virtualenv)"
  pipx ensurepath >/dev/null 2>&1 || true
  for pkg in pre-commit checkov zizmor; do
    have "$pkg" || pipx install --quiet "$pkg"
  done
  ok "pre-commit checkov zizmor"
}

check_docker() {
  if docker info >/dev/null 2>&1; then
    ok "docker $(docker version --format '{{.Server.Version}}')"
    return
  fi
  warn "Docker is not reachable from WSL."
  cat <<'EOF'
    Option A (easiest): install Docker Desktop on Windows, then
       Settings > Resources > WSL integration > enable your Ubuntu distro.
    Option B: Docker Engine inside WSL:
       curl -fsSL https://get.docker.com | sudo sh
       sudo usermod -aG docker "$USER"   # then close and reopen the terminal
    Re-run this script afterwards to confirm.
EOF
}

summary() {
  echo
  info "Versions"
  for cmd in docker kubectl kind kustomize helm terraform gcloud gh trivy hadolint gitleaks actionlint kubeconform tflint k9s; do
    if have "$cmd"; then printf '  %-12s %s\n' "$cmd" "$(command -v "$cmd")"; else printf '  %-12s MISSING\n' "$cmd"; fi
  done
  echo
  info "Next: open a NEW terminal (PATH changes), then follow docs/labs/01-workstation.md"
}

main() {
  check_platform
  apt_base
  install_kubectl
  install_helm
  install_terraform
  install_gcloud
  install_gh
  install_pinned_binaries
  install_python_tools
  check_docker
  summary
}

main "$@"
