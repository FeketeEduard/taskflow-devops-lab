#!/usr/bin/env python3
"""Generate k8s/monitoring/prometheusrule.yaml from monitoring/prometheus/alerts.yml.

One source of truth for alert rules, two consumers (docker compose and the
Prometheus Operator in Kubernetes). CI re-runs this script and fails if the
committed file differs ("drift detection"):

    python3 scripts/gen-prometheusrule.py && git diff --exit-code k8s/monitoring/
"""

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "monitoring/prometheus/alerts.yml"
TARGET = ROOT / "k8s/monitoring/prometheusrule.yaml"

# Alerts that only make sense in Kubernetes (they use kube-state-metrics).
K8S_ONLY = """
- name: taskflow.kubernetes
  rules:
    - alert: TaskflowPodRestarting
      expr: increase(kube_pod_container_status_restarts_total{namespace=~"taskflow.*"}[15m]) > 2
      labels:
        severity: warning
      annotations:
        summary: "Pod {{ $labels.namespace }}/{{ $labels.pod }} restarted more than twice in 15 minutes"
        runbook: "docs/labs/10-incident-response.md#taskflowpodrestarting"
    - alert: TaskflowNoReadyPods
      expr: |
        sum by (namespace) (
          kube_deployment_status_replicas_available{namespace=~"taskflow.*", deployment="taskflow"}
        ) == 0
      for: 2m
      labels:
        severity: critical
      annotations:
        summary: "No ready TaskFlow pods in {{ $labels.namespace }}"
        runbook: "docs/labs/10-incident-response.md#taskflownoreadypods"
"""

HEADER = """# GENERATED from monitoring/prometheus/alerts.yml by scripts/gen-prometheusrule.py
# (plus Kubernetes-only alerts). Do not edit by hand: edit alerts.yml and regenerate.
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: taskflow
  labels:
    app.kubernetes.io/name: taskflow
spec:
  groups:"""


def indent(text: str, spaces: int) -> str:
    pad = " " * spaces
    return "\n".join(pad + line if line.strip() else line for line in text.splitlines())


def main() -> None:
    groups = SOURCE.read_text().split("groups:", 1)[1]
    body = indent(groups, 2) + "\n" + indent(K8S_ONLY, 4) + "\n"
    TARGET.write_text(HEADER + body)
    print(f"wrote {TARGET.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
