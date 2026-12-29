# TaskFlow DevOps Lab

A complete, realistic **cloud / DevOps engineering playground** built around a small Python API.
Everything a platform team owns is here and wired together: tests, containers, CI/CD with security
gates, Kubernetes, monitoring, Terraform on GCP, ops scripts - plus **ten vulnerable pull requests** to
review and **nine incident scenarios** to debug.

> Start with **[docs/labs/00-day-one.md](docs/labs/00-day-one.md)** - your onboarding as the new
> platform engineer at "TaskFlow".

```mermaid
flowchart LR
    dev[feature branch] -->|PR| ci[CI: 9 gates]
    ci -->|merge| main[(main)]
    main --> pub[build once, push by digest]
    pub --> stg[staging<br/>auto-deploy + smoke test]
    stg --> ok{{approval}} --> prod[production]
    pub --> ar[(Artifact Registry)]
    stg & prod --> gke[(GKE)]
    gke --> mon[Prometheus + Grafana + alerts]
```

## Quick start

```bash
make install && make test        # Python venv + 73 tests (4 of them need PostgreSQL)
make up                          # app + PostgreSQL + Prometheus + Grafana in docker compose
make load                        # traffic for the dashboards (Grafana on http://localhost:3000)
make kind-up && make monitoring  # the same app on a local 3-node Kubernetes cluster
make ci                          # every CI gate, locally, with a scoreboard
make help                        # all commands
```

New machine? `bash scripts/bootstrap-wsl.sh` installs the whole toolbox (Ubuntu / WSL2).

## The learning path

| Lab | You learn | Cost |
|---|---|---|
| [00 Day one](docs/labs/00-day-one.md) | the board, the architecture, the house rules | - |
| [01 Workstation](docs/labs/01-workstation.md) | WSL2, Docker, CLI toolbox, GitHub, pre-commit | free |
| [02 App & tests](docs/labs/02-app-and-tests.md) | reading the code; unit/API/security/integration tests; fixtures, parametrize, fakes, coverage | free |
| [03 Containers](docs/labs/03-containers.md) | multi-stage, non-root images; layer caching; Trivy; compose | free |
| [04 GitHub Actions](docs/labs/04-github-actions.md) | CI anatomy, SHA pinning, permissions, branch protection as code | free |
| [05 Kubernetes](docs/labs/05-kubernetes.md) | kind, kubectl, probes, rollouts, rollbacks, HPA, PDB, NetworkPolicy, backups | free |
| [06 Monitoring](docs/labs/06-monitoring.md) | Prometheus, PromQL, Grafana, alerting, SLOs | free |
| [07 GCP + Terraform](docs/labs/07-gcp-terraform.md) | cost guardrails, Terraform, GKE, Workload Identity Federation | ~$5-30/month, scripted pause/teardown |
| [08 Continuous deployment](docs/labs/08-continuous-deployment.md) | staging/prod environments, approvals, rollback, GitOps | same |
| [09 Security challenges](docs/labs/09-security-challenges.md) | review 10 developer PRs; write tests that catch what scanners can't | free |
| [10 Incident response](docs/labs/10-incident-response.md) | on-call drill with 9 random failure scenarios; runbooks; postmortems | free |
| [11 Scripting](docs/labs/11-scripting.md) | production-grade Bash and Python for ops | free |
| [Interview prep](docs/INTERVIEW-PREP.md) | how to talk about all of it | - |

Spoilers: [docs/SOLUTIONS.md](docs/SOLUTIONS.md).

## Repository map

| Path | What |
|---|---|
| `app/` | FastAPI service: token auth, task CRUD, Prometheus metrics, JSON logs, fault injection |
| `tests/` | unit, API, security (attacker scenarios), PostgreSQL integration, script tests |
| `Dockerfile`, `docker-compose.yml` | hardened multi-stage image; local stack with monitoring |
| `k8s/` | Kustomize base + overlays (local, staging, production), PostgreSQL StatefulSet, monitoring CRs |
| `terraform/` | GCP: VPC + NAT, private zonal GKE on Spot, Artifact Registry, Workload Identity Federation, budget |
| `.github/workflows/` | `ci.yml` (PR gates), `cd.yml` (deploy), `codeql.yml`, `security-nightly.yml` |
| `monitoring/` | Prometheus config + tested alert rules; Grafana provisioning + dashboard generator |
| `scripts/` | bootstrap, kind, monitoring, deploy, smoke test, backup, k8s doctor, chaos, GCP cost control |
| `load/` | k6 load test with latency/error thresholds |
| `docs/` | the labs |

## Security controls (what the pipeline enforces)

Hash-locked dependencies - non-root, read-only containers - SAST (Bandit, CodeQL) - secret scanning
(gitleaks, push protection) - dependency audit (pip-audit, dependency review, Dependabot) - image
scanning (Trivy, nightly re-scan) - policy as code (Checkov, hadolint, kubeconform) - workflow
security (actionlint, zizmor, SHA-pinned actions, least-privilege tokens) - Pod Security Admission
`restricted` - default-deny NetworkPolicies - keyless CI-to-cloud auth (OIDC/WIF) restricted to `main`
and protected environments - provenance attestations - branch protection via ruleset.

## The developer branches (lab 09)

| Branch | Pipeline |
|---|---|
| `feature/task-search`, `feature/notifications`, `feature/yaml-import`, `chore/simplify-dockerfile`, `chore/debug-access-in-cluster`, `infra/remote-access-and-reports-bucket`, `ci/auto-label-prs` | red - find out why |
| `feature/copy-task`, `feature/complete-all`, `perf/cache-token-lookups` | **green** - and still vulnerable |

They contain intentionally insecure code and a fake credential. Never merge them as they are.

## Verification status (honest notes)

Verified while building this repo: the full test suite on SQLite **and PostgreSQL 16** (73 tests, 95 %
coverage), ruff, mypy --strict, Bandit, pip-audit, gitleaks, hadolint, ShellCheck, yamllint,
kubeconform (all overlays + CRDs), Checkov (Dockerfile, K8s, Terraform, workflows - 0 failures),
actionlint, zizmor, `terraform validate` against the real Google provider 7.x, promtool rule tests, a
live Prometheus scraping the app, every dashboard query, the k6 test, the load generator, the smoke
test, the backup script, and that each developer branch is caught (or not) exactly as described -
including working exploits for the SQL injection and YAML RCE branches.

**Not executed** (the build environment had no container registry access and no cloud account):
building the Docker image, the kind cluster, the Grafana UI, a real GitHub Actions run, and
`terraform apply` on GCP. These were checked statically and follow the tools' documentation, but your
first runs are the real test. If something breaks there, debugging it *is* the exercise - and it's
exactly what the job looks like.

## Versions (December 2026)

Python 3.13, FastAPI 0.170, SQLAlchemy 2.1, PostgreSQL 17 (16 in local tests), Prometheus 3.17, Grafana
12.4, kube-prometheus-stack 96.11, kind 0.33, kustomize 5.8, Helm 4, Terraform 1.17 with the Google
provider 7.x, Trivy 0.70, gitleaks 8.30, Checkov 3.4, zizmor 1.33. Dependabot keeps them moving.
