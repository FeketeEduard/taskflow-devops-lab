#!/usr/bin/env bash
# Install pinned, checksum-verified CLI tools into a bin directory.
#
#   scripts/ci/install-tools.sh actionlint gitleaks hadolint      # -> ~/.local/bin
#   BIN_DIR=/usr/local/bin sudo -E scripts/ci/install-tools.sh kind
#
# Used by BOTH the CI workflows and scripts/bootstrap-wsl.sh, so your laptop
# and the pipeline run exactly the same versions ("works on my machine" fix).
#
# Why pin + verify a SHA-256?  In March 2026 attackers hijacked the release
# tags of a popular security scanner's GitHub Action and shipped a
# credential stealer to every pipeline that used "latest". A pinned version
# with a known checksum cannot silently change under you.
#
# To upgrade a tool: change VERSION and SHA256 below (the checksum comes from
# the project's release page / checksums file), open a PR, let CI prove it.
set -euo pipefail

BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

# tool -> "version|sha256|url|path-inside-archive"   (linux/amd64)
declare -A TOOLS=(
  [actionlint]="1.7.12|8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8|https://github.com/rhysd/actionlint/releases/download/v{v}/actionlint_{v}_linux_amd64.tar.gz|actionlint"
  [gitleaks]="8.30.1|551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb|https://github.com/gitleaks/gitleaks/releases/download/v{v}/gitleaks_{v}_linux_x64.tar.gz|gitleaks"
  [hadolint]="2.18.0|5b4c1223c8490760ac79cc6993233a265c6f939ebd76c6abe86b4780b4753c68|https://github.com/hadolint/hadolint/releases/download/v{v}/hadolint-linux-x86_64|"
  [kubeconform]="0.8.0|9bc2bffbf71f261128533edaf912153948b7ff238f9a531ae6d34466ec287883|https://github.com/yannh/kubeconform/releases/download/v{v}/kubeconform-linux-amd64.tar.gz|kubeconform"
  [tflint]="0.66.0|22be11cadc25cd02401e94c0ccc91aa63467debb8485c2a755d98f4c0a9d1e2e|https://github.com/terraform-linters/tflint/releases/download/v{v}/tflint_linux_amd64.zip|tflint"
  [trivy]="0.70.0|8b4376d5d6befe5c24d503f10ff136d9e0c49f9127a4279fd110b727929a5aa9|https://github.com/aquasecurity/trivy/releases/download/v{v}/trivy_{v}_Linux-64bit.tar.gz|trivy"
  [kind]="0.33.0|aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d|https://github.com/kubernetes-sigs/kind/releases/download/v{v}/kind-linux-amd64|"
  [kustomize]="5.8.3|cb9e31198d3f63b44848bd0afc4c8efc56e6cfef9c93a4a39a211940e6decd61|https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv{v}/kustomize_v{v}_linux_amd64.tar.gz|kustomize"
  [k6]="2.4.0|5a5ecf23529ccf93135bc7e5b0c1cd5126ecf5f2672e22eed1556a0ab74abb87|https://github.com/grafana/k6/releases/download/v{v}/k6-v{v}-linux-amd64.tar.gz|k6-v{v}-linux-amd64/k6"
  [k9s]="0.60.0|5a85507b091a02d5891c90c2265d94f3ceb87b37bd9104f463fb919e7d71c53d|https://github.com/derailed/k9s/releases/download/v{v}/k9s_Linux_amd64.tar.gz|k9s"
)

usage() {
  echo "usage: $0 <tool>...   available: ${!TOOLS[*]}" >&2
  exit 2
}

install_tool() {
  local name="$1" spec version sha url member tmp
  spec="${TOOLS[$name]:-}"
  [[ -n "$spec" ]] || { echo "unknown tool: $name" >&2; usage; }
  IFS='|' read -r version sha url member <<<"$spec"
  url="${url//\{v\}/$version}"
  member="${member//\{v\}/$version}"

  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064  # expand $tmp now, on purpose
  trap "rm -rf '$tmp'" RETURN

  echo "==> $name $version"
  curl -fsSL --retry 3 -o "$tmp/download" "$url"
  echo "$sha  $tmp/download" | sha256sum --check --quiet - \
    || { echo "CHECKSUM MISMATCH for $name - refusing to install" >&2; return 1; }

  mkdir -p "$BIN_DIR"
  case "$url" in
    *.tar.gz) tar -xzf "$tmp/download" -C "$tmp" "$member" && install -m 0755 "$tmp/$member" "$BIN_DIR/$name" ;;
    *.zip)    (cd "$tmp" && unzip -q download "$member") && install -m 0755 "$tmp/$member" "$BIN_DIR/$name" ;;
    *)        install -m 0755 "$tmp/download" "$BIN_DIR/$name" ;;
  esac
  echo "    installed $BIN_DIR/$name"
}

(($#)) || usage
if [[ "$(uname -m)" != "x86_64" ]]; then
  echo "This installer pins linux/amd64 builds; on $(uname -m) install the tools another way." >&2
  exit 1
fi
for tool in "$@"; do
  install_tool "$tool"
done
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "note: add $BIN_DIR to your PATH" ;;
esac
