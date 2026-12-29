#!/usr/bin/env bash
# Delete the local kind cluster (everything inside it is gone, including the database).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_cmd kind

if confirm "Delete kind cluster 'taskflow' and all its data?"; then
  kind delete cluster --name taskflow
  ok "deleted"
else
  info "aborted"
fi
