#!/usr/bin/env bash
# Run (almost) every CI gate locally, in one go, and print a scoreboard.
#   make ci      (or: scripts/ci/check-all.sh)
#
# Tools that are not installed are SKIPPED with a note instead of failing,
# so this is useful from day one. Run scripts/bootstrap-wsl.sh for full coverage.
set -uo pipefail   # no -e: we want to run every check even if one fails
ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
cd "$ROOT" || exit 1

declare -a NAMES RESULTS
run() {
  local name="$1" tool="$2"
  shift 2
  if ! command -v "$tool" >/dev/null 2>&1; then
    NAMES+=("$name"); RESULTS+=("SKIP ($tool not installed)")
    return
  fi
  printf '\n\033[1m=== %s\033[0m\n' "$name"
  if "$@"; then NAMES+=("$name"); RESULTS+=("PASS"); else NAMES+=("$name"); RESULTS+=("FAIL"); fi
}

run "ruff lint"          ruff        ruff check .
run "ruff format"        ruff        ruff format --check .
run "mypy"               mypy        mypy app
run "yamllint"           yamllint    yamllint --strict .
run "shellcheck"         shellcheck  bash -c 'shellcheck scripts/*.sh scripts/*/*.sh'
run "pytest + coverage"  pytest      pytest -q --cov
run "bandit (SAST)"      bandit      bandit -q -c pyproject.toml -r app
run "pip-audit (CVEs)"   pip-audit   pip-audit --require-hashes --disable-pip -r requirements.txt
run "gitleaks (secrets)" gitleaks    gitleaks git --log-opts=HEAD --redact --no-banner .
run "hadolint"           hadolint    hadolint Dockerfile
# shellcheck disable=SC2016  # $o must expand inside the inner bash, not here
run "kubeconform"        kubeconform bash -c 'for o in local staging production; do kustomize build k8s/overlays/$o | kubeconform -strict -summary || exit 1; done'
run "checkov (IaC)"      checkov     scripts/ci/run-checkov.sh
run "actionlint"         actionlint  actionlint
run "zizmor"             zizmor      zizmor --offline --min-severity medium .github/workflows
run "promtool rules"     promtool    bash -c 'cd monitoring/prometheus && promtool test rules alerts.test.yml'
run "terraform fmt"      terraform   terraform -chdir=terraform fmt -check -recursive

printf '\n\033[1m%-22s %s\033[0m\n' "CHECK" "RESULT"
failed=0
for i in "${!NAMES[@]}"; do
  case "${RESULTS[$i]}" in
    PASS) color=32 ;;
    FAIL) color=31; failed=1 ;;
    *) color=33 ;;
  esac
  printf '%-22s \033[%sm%s\033[0m\n' "${NAMES[$i]}" "$color" "${RESULTS[$i]}"
done
exit "$failed"
