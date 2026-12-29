# Lab 06 - Monitoring and alerting (OPS-106)

**Goal:** understand how Prometheus collects metrics, query them with PromQL, read the Grafana
dashboard like an on-call engineer, and make an alert fire on purpose.

> "If it's not monitored, it's not in production." You can't fix what you can't see, and you
> shouldn't learn about an outage from your users.

---

## 1. The model

```mermaid
flowchart LR
    app["TaskFlow pods<br/>GET /metrics"] -->|"scrape every 15 s (PULL)"| prom[(Prometheus<br/>time-series DB)]
    prom -->|evaluates rules| am[Alertmanager] -->|"e-mail / Slack / PagerDuty"| you((on-call))
    prom -->|PromQL| graf[Grafana dashboards]
```

- **Pull, not push:** Prometheus calls `/metrics` on each target. If a target stops answering,
  `up == 0` - the absence of data is itself a signal.
- Open http://localhost:8000/metrics (compose) and read it. Each line is a **time series**: a metric
  name + labels + a value.

### Metric types (all four appear in `app/observability.py`)

| Type | Example | Rule |
|---|---|---|
| Counter | `taskflow_http_requests_total` | only goes up; you almost always use `rate()` on it |
| Gauge | `taskflow_http_requests_in_progress` | goes up and down; use it directly |
| Histogram | `taskflow_http_request_duration_seconds_bucket` | counts per latency bucket -> percentiles with `histogram_quantile` |
| Info-style gauge | `taskflow_build_info{version=...} 1` | metadata as labels (which version is running?) |

### Labels and cardinality

Every unique label combination is a separate series stored in memory. We label requests by **route
template** (`/api/v1/tasks/{task_id}`), never the raw path. With raw paths, 1 million tasks = 1 million
series = Prometheus OOM. Never put user ids, emails, request ids or full URLs in labels - those
belong in **logs**.

## 2. PromQL - learn these 8 queries

Run them in Prometheus (http://localhost:9090 -> Graph) while `make load` is running:

```promql
# 1. requests per second, total
sum(rate(taskflow_http_requests_total[5m]))

# 2. ...per route
sum by (route) (rate(taskflow_http_requests_total[5m]))

# 3. error ratio (5xx / all)
sum(rate(taskflow_http_requests_total{status=~"5.."}[5m]))
  / sum(rate(taskflow_http_requests_total[5m]))

# 4. 95th percentile latency
histogram_quantile(0.95, sum by (le) (rate(taskflow_http_request_duration_seconds_bucket[5m])))

# 5. p95 per route (which endpoint is slow?)
histogram_quantile(0.95, sum by (le, route) (rate(taskflow_http_request_duration_seconds_bucket[5m])))

# 6. tasks created in the last hour
sum(increase(taskflow_tasks_created_total[1h]))

# 7. is it up?
up{job="taskflow"}

# 8. the recording rules we pre-computed (monitoring/prometheus/alerts.yml)
taskflow:http_errors:ratio_rate5m
```

Why `rate()`? A counter's raw value ("12 345 requests since the process started") is useless - it
resets when the pod restarts. `rate()` gives per-second speed and handles resets.

## 3. The dashboard

Grafana -> TaskFlow -> **Service Overview**. It follows the **RED method** for request-driven services:

- **R**ate - traffic by route
- **E**rrors - responses by status code, error ratio vs the 5 % alert line
- **D**uration - p50/p95/p99 latency (averages lie: one 10 s request hides behind 99 fast ones)

(For infrastructure - nodes, disks - you'd use the **USE** method: Utilization, Saturation, Errors.)

The dashboard is **code**: `monitoring/grafana/build_dashboard.py` generates
`monitoring/grafana/dashboards/taskflow.json`. CI fails if someone edits the generator but forgets to
regenerate (the "generated files are up to date" step). Try: add a panel to the Python, run
`make generate`, restart Grafana (`docker compose restart grafana`).

## 4. Alerts

`monitoring/prometheus/alerts.yml`:

```yaml
- alert: TaskflowHighErrorRate
  expr: taskflow:http_errors:ratio_rate5m > 0.05 and taskflow:http_requests:rate5m > 0.1
  for: 2m
```

- `for: 2m` - must be true for 2 minutes before firing (no pages for a single blip).
- `and ...rate5m > 0.1` - don't alert on 1 failed request out of 2 at 3 AM.
- Every alert has a `runbook` annotation -> `docs/labs/10-incident-response.md`.

Alert rules have **unit tests**: `monitoring/prometheus/alerts.test.yml` feeds fake series into the
rules and asserts what fires. Run `cd monitoring/prometheus && promtool test rules alerts.test.yml`.
CI runs it too.

### Make it fire

```bash
# in .env set TASKFLOW_CHAOS_ERROR_RATE=0.3   (30 % of API requests return 503)
docker compose up -d app          # recreate with the new env
make load RPS=10
```

Prometheus -> **Alerts**: `TaskflowHighErrorRate` goes *pending*, then *firing* after 2 minutes.
Grafana's error panel crosses the red line. Set it back to 0, recreate, watch it resolve. Do the same
with `TASKFLOW_CHAOS_LATENCY_MS=800` and `TaskflowHighLatency` (5 minutes).

## 5. Monitoring in Kubernetes

On kind (and later GKE) we use **kube-prometheus-stack** - the de-facto standard Helm chart:
Prometheus Operator + Prometheus + Alertmanager + Grafana + node-exporter + kube-state-metrics.

```bash
make monitoring            # scripts/monitoring-up.sh
kubectl -n monitoring get pods
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

Differences from compose (and why):

| docker compose | Kubernetes |
|---|---|
| `scrape_configs` with a fixed `app:8000` | a **ServiceMonitor** (`k8s/monitoring/servicemonitor.yaml`) - "scrape every Service with this label", pods can come and go |
| `alerts.yml` file | a **PrometheusRule** object, generated from the same `alerts.yml` (`scripts/gen-prometheusrule.py`) + K8s-only alerts (restarts, no ready pods) |
| dashboard file provisioning | a ConfigMap labelled `grafana_dashboard=1`; Grafana's sidecar loads it |

Also explore the built-in dashboards: *Kubernetes / Compute Resources / Namespace (Pods)* - CPU and
memory per pod vs requests/limits. That's how you right-size resources (and save money).

Port-forward the app (`kubectl -n taskflow port-forward svc/taskflow 8080:80`), run
`make load URL=http://localhost:8080`, and find your traffic in Grafana. Then:
`kubectl -n taskflow set env deploy/taskflow TASKFLOW_CHAOS_ERROR_RATE=0.3` and watch the alert in
Alertmanager (`kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093`).
Undo with `make fix`.

## 6. SLIs, SLOs and error budgets (the language of SRE)

- **SLI** (indicator): what you measure. "Share of requests answered without a 5xx in < 500 ms."
- **SLO** (objective): the target. "99.5 % over 30 days."
- **Error budget**: 100 % - SLO = 0.5 % = ~3.6 hours of "badness" per month. While budget remains, ship
  features fast; when it's spent, freeze risky changes and fix reliability.

Exercise: write the PromQL for the SLI above (hint: combine `status!~"5.."` with the `le="0.5"`
histogram bucket).

## 7. Logs and traces - next steps

- **Logs:** our app logs JSON to stdout. On GKE they land in Cloud Logging automatically (try
  *Logs Explorer*: `jsonPayload.status>=500`). Self-hosted: **Loki** + **Grafana Alloy** as the
  collector. (Promtail, the old Loki agent, reached end of life in March 2026 - you'll still see it in
  old tutorials.)
- **Traces:** OpenTelemetry instruments requests across services; with one service the value is small,
  but it's the third pillar of observability and appears in many job ads.

## Done when

- [ ] you can write queries 1-5 from memory and explain `rate()` and `histogram_quantile`
- [ ] you made `TaskflowHighErrorRate` fire and resolve, in compose AND in kind
- [ ] you can explain cardinality and why user ids never go in labels
