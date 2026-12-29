#!/usr/bin/env python3
"""Generates monitoring/grafana/dashboards/taskflow.json ("dashboards as code").

Writing the dashboard in Python instead of hand-editing 600 lines of JSON
keeps it reviewable. Regenerate after changes:
    python3 monitoring/grafana/build_dashboard.py

The same JSON is used by docker compose (file provisioning) and by
Kubernetes (k8s/monitoring/kustomization.yaml turns it into a ConfigMap that
the Grafana sidecar of kube-prometheus-stack picks up).
"""

import json
from pathlib import Path

DS = {"type": "prometheus", "uid": "prometheus"}
SEL = 'namespace=~"$namespace", instance=~"$instance"'
_next_id = iter(range(1, 100))


def target(expr: str, legend: str = "", ref: str = "A") -> dict:
    return {"datasource": DS, "expr": expr, "legendFormat": legend or "__auto", "refId": ref}


def stat(title: str, expr: str, unit: str, x: int, thresholds: list[tuple[str, float | None]]) -> dict:
    return {
        "id": next(_next_id),
        "type": "stat",
        "title": title,
        "datasource": DS,
        "gridPos": {"h": 4, "w": 4, "x": x, "y": 0},
        "targets": [target(expr)],
        "options": {
            "reduceOptions": {"calcs": ["lastNotNull"]},
            "colorMode": "background",
            "graphMode": "area",
        },
        "fieldConfig": {
            "defaults": {
                "unit": unit,
                "decimals": 2,
                "thresholds": {
                    "mode": "absolute",
                    "steps": [{"color": c, "value": v} for c, v in thresholds],
                },
            },
            "overrides": [],
        },
    }


def timeseries(
    title: str,
    targets: list[dict],
    unit: str,
    x: int,
    y: int,
    w: int = 12,
    stack: bool = False,
    description: str = "",
    threshold: float | None = None,
) -> dict:
    custom: dict = {"lineWidth": 2, "fillOpacity": 15, "showPoints": "never"}
    if stack:
        custom["stacking"] = {"mode": "normal", "group": "A"}
    steps = [{"color": "green", "value": None}]
    if threshold is not None:
        steps.append({"color": "red", "value": threshold})
        custom["thresholdsStyle"] = {"mode": "line+area"}
    return {
        "id": next(_next_id),
        "type": "timeseries",
        "title": title,
        "description": description,
        "datasource": DS,
        "gridPos": {"h": 8, "w": w, "x": x, "y": y},
        "targets": targets,
        "options": {"legend": {"displayMode": "table", "placement": "bottom", "calcs": ["mean", "max"]}},
        "fieldConfig": {
            "defaults": {"unit": unit, "custom": custom, "thresholds": {"mode": "absolute", "steps": steps}},
            "overrides": [],
        },
    }


def variable(name: str, label: str) -> dict:
    return {
        "name": name,
        "label": label,
        "type": "query",
        "datasource": DS,
        "query": {"query": f"label_values(taskflow_build_info, {name})", "refId": name},
        "definition": f"label_values(taskflow_build_info, {name})",
        "includeAll": True,
        "multi": True,
        # ".*" also matches series WITHOUT the label (docker compose has no namespace)
        "allValue": ".*",
        "current": {"selected": True, "text": ["All"], "value": ["$__all"]},
        "refresh": 2,
        "sort": 1,
    }


req = f"sum(rate(taskflow_http_requests_total{{{SEL}}}[$__rate_interval]))"
err = f'sum(rate(taskflow_http_requests_total{{{SEL}, status=~"5.."}}[$__rate_interval]))'
lat = (
    "histogram_quantile({q}, sum by (le) (rate(taskflow_http_request_duration_seconds_bucket{{"
    + SEL
    + "}}[$__rate_interval])))"
)

panels = [
    stat("Requests / s", req, "reqps", 0, [("blue", None)]),
    stat(
        "Error ratio (5xx)",
        f"{err} / clamp_min({req}, 1e-9)",
        "percentunit",
        4,
        [("green", None), ("orange", 0.01), ("red", 0.05)],
    ),
    stat("p95 latency", lat.format(q=0.95), "s", 8, [("green", None), ("orange", 0.25), ("red", 0.5)]),
    stat(
        "In-flight requests",
        f"sum(taskflow_http_requests_in_progress{{{SEL}}})",
        "short",
        12,
        [("green", None), ("orange", 20)],
    ),
    stat(
        "Tasks created (1h)",
        f"sum(increase(taskflow_tasks_created_total{{{SEL}}}[1h]))",
        "short",
        16,
        [("purple", None)],
    ),
    stat("Instances up", f'sum(up{{job=~"taskflow.*", {SEL}}})', "short", 20, [("red", None), ("green", 1)]),
    timeseries(
        "Traffic by route",
        [
            target(
                f"sum by (route) (rate(taskflow_http_requests_total{{{SEL}}}[$__rate_interval]))", "{{route}}"
            )
        ],
        "reqps",
        0,
        4,
        description="RED method: Rate. Which endpoints get the traffic?",
    ),
    timeseries(
        "Responses by status code",
        [
            target(
                f"sum by (status) (rate(taskflow_http_requests_total{{{SEL}}}[$__rate_interval]))",
                "{{status}}",
            )
        ],
        "reqps",
        12,
        4,
        stack=True,
        description="RED method: Errors. 4xx = client mistakes, 5xx = our fault.",
    ),
    timeseries(
        "Latency percentiles",
        [
            target(lat.format(q=0.50), "p50", "A"),
            target(lat.format(q=0.95), "p95", "B"),
            target(lat.format(q=0.99), "p99", "C"),
        ],
        "s",
        0,
        12,
        threshold=0.5,
        description="RED method: Duration. Averages hide pain - watch p95/p99. Red line = alert threshold.",
    ),
    timeseries(
        "Error ratio vs. 5% alert threshold",
        [target(f"{err} / clamp_min({req}, 1e-9)", "5xx ratio")],
        "percentunit",
        12,
        12,
        threshold=0.05,
        description="TaskflowHighErrorRate fires when this stays above the red line for 2 minutes.",
    ),
    timeseries(
        "Slowest routes (p95)",
        [
            target(
                "histogram_quantile(0.95, sum by (le, route) (rate(taskflow_http_request_duration_seconds_bucket{"
                + SEL
                + "}[$__rate_interval])))",
                "{{route}}",
            )
        ],
        "s",
        0,
        20,
    ),
    timeseries(
        "Business metrics",
        [
            target(
                f"sum(rate(taskflow_tasks_created_total{{{SEL}}}[$__rate_interval])) * 60", "tasks / min", "A"
            ),
            target(
                f"sum(rate(taskflow_users_created_total{{{SEL}}}[$__rate_interval])) * 60",
                "sign-ups / min",
                "B",
            ),
        ],
        "short",
        12,
        20,
        description="Not every useful metric is technical.",
    ),
]

dashboard = {
    "uid": "taskflow-overview",
    "title": "TaskFlow - Service Overview",
    "description": "RED metrics (Rate, Errors, Duration) for the TaskFlow API",
    "tags": ["taskflow", "red"],
    "timezone": "browser",
    "schemaVersion": 39,
    "version": 1,
    "editable": True,
    "graphTooltip": 1,
    "refresh": "10s",
    "time": {"from": "now-30m", "to": "now"},
    "templating": {"list": [variable("namespace", "Namespace"), variable("instance", "Instance")]},
    "annotations": {"list": []},
    "panels": panels,
}

out = Path(__file__).parent / "dashboards" / "taskflow.json"
out.write_text(json.dumps(dashboard, indent=2) + "\n")
print(f"wrote {out}")
