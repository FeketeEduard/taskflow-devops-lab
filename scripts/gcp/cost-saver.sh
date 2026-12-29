#!/usr/bin/env bash
# Stop paying for nodes when you are not studying.
#
#   scripts/gcp/cost-saver.sh pause     # scale the node pool to 0 (pods stop, disks + config stay)
#   scripts/gcp/cost-saver.sh resume    # back to 2 nodes (~3-5 minutes)
#   scripts/gcp/cost-saver.sh status
#
# With 0 nodes you still pay a few cents/day for persistent disks; the cluster
# management fee of ONE zonal cluster is covered by the GKE free tier.
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

CLUSTER="${GKE_CLUSTER:-taskflow}"
ZONE="${GKE_LOCATION:-europe-west1-b}"
POOL="main"
NODES="${NODES:-2}"
require_cmd gcloud

resize() {
  gcloud container clusters resize "$CLUSTER" --zone "$ZONE" --node-pool "$POOL" --num-nodes "$1" --quiet
}

case "${1:-status}" in
  pause)
    info "scaling $CLUSTER/$POOL to 0 nodes"
    resize 0
    ok "paused - workloads are stopped until you run: $0 resume"
    ;;
  resume)
    info "scaling $CLUSTER/$POOL to $NODES nodes"
    resize "$NODES"
    gcloud container clusters get-credentials "$CLUSTER" --zone "$ZONE" >/dev/null
    ok "resumed - pods will be rescheduled automatically (check: kubectl get pods -A)"
    ;;
  status)
    gcloud container node-pools describe "$POOL" --cluster "$CLUSTER" --zone "$ZONE" \
      --format='table(name, config.machineType, config.spot, initialNodeCount, status)'
    gcloud compute instances list --filter="name~gke-$CLUSTER" --format='table(name, status, zone.basename())'
    ;;
  *)
    die "usage: $0 pause|resume|status"
    ;;
esac
