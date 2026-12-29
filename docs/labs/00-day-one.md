# Day 1 at TaskFlow - your onboarding

> **From:** Ioana (Platform Team Lead)
> **To:** you
> **Subject:** Welcome to the platform team!
>
> Hi and welcome! Glad you're here.
>
> Quick context: TaskFlow is a small task-tracking API. Three developers (Andrei, Maria, Bogdan) write
> features; **we** (the platform team) own everything between their laptop and production: the
> containers, the CI/CD pipeline, Kubernetes, monitoring, cloud costs and security gates.
>
> The previous platform engineer left the repo in good shape, but you need to know it inside out
> before you're on call. I put your first tickets on the board below - do them roughly in order. Don't
> rush: understanding *why* each thing is there matters more than finishing fast. Ask questions
> (in this lab: ask Claude).
>
> One rule: **nothing reaches `main` without a green pipeline.** The devs have a few PRs open right
> now. Some of them are... let's say "educational". Review them like a pro.
>
> See you at stand-up,
> Ioana

---

## Your board

| Ticket | Title | Lab | Est. time |
|---|---|---|---|
| OPS-101 | Set up your workstation (WSL2, Docker, CLI tools) and push the repo to your GitHub | [01-workstation](01-workstation.md) | 1.5 h |
| OPS-102 | Run the API locally, read the code, run the tests, write one new test | [02-app-and-tests](02-app-and-tests.md) | 2 h |
| OPS-103 | Build the container, scan it, run the full stack with docker compose | [03-containers](03-containers.md) | 1.5 h |
| OPS-104 | Understand the CI pipeline, protect `main`, open your first PR | [04-github-actions](04-github-actions.md) | 2 h |
| OPS-105 | Deploy to a local Kubernetes cluster (kind); practise rollouts and rollbacks | [05-kubernetes](05-kubernetes.md) | 3 h |
| OPS-106 | Install Prometheus + Grafana, generate load, make an alert fire | [06-monitoring](06-monitoring.md) | 2 h |
| OPS-107 | **Cost guardrails first**, then provision GCP with Terraform | [07-gcp-terraform](07-gcp-terraform.md) | 3 h |
| OPS-108 | Turn on continuous deployment to GKE (staging auto, production with approval) | [08-continuous-deployment](08-continuous-deployment.md) | 2 h |
| OPS-109 | Review the 10 open developer PRs - block the dangerous ones | [09-security-challenges](09-security-challenges.md) | 3-4 h |
| OPS-110 | On-call drill: random incidents in the cluster | [10-incident-response](10-incident-response.md) | 2 h |
| OPS-111 | Get fluent with the ops scripts; write two of your own | [11-scripting](11-scripting.md) | 2-3 h |
| OPS-112 | Prepare to explain all of this in an interview | [../INTERVIEW-PREP.md](../INTERVIEW-PREP.md) | 1 h |

That is roughly two weeks of evenings, or one intense week. You don't need GCP until OPS-107: everything
before it runs on your laptop for free.

## How the pieces fit together

```mermaid
flowchart LR
    dev["Developer<br/>feature branch"] -->|pull request| ci
    subgraph ci["CI - .github/workflows/ci.yml"]
        direction TB
        l[lint + types] --> t[unit/API/security tests]
        t --> i[integration tests<br/>real PostgreSQL]
        s[SAST + secrets +<br/>dependency audit]
        x[IaC policy checks<br/>Docker/K8s/Terraform]
        w[workflow security]
        b[build image -> Trivy -> smoke test]
    end
    ci -->|"all green -> merge"| main[(main)]
    main --> cd
    subgraph cd["CD - .github/workflows/cd.yml"]
        direction TB
        p[build + push image<br/>by digest] --> st[deploy staging<br/>automatic]
        st --> ap{{manual approval}}
        ap --> pr[deploy production]
    end
    p --> ar[(Artifact Registry)]
    st --> gke[(GKE cluster)]
    pr --> gke
    gke --> prom[Prometheus] --> graf[Grafana dashboards + alerts]
```

## Rules of the house (worth memorising - these are interview answers)

1. **Everything as code.** Infrastructure (Terraform), deployments (Kubernetes YAML), dashboards (JSON
   generated from Python), alert rules, even branch protection (`scripts/github/protect-main.sh`).
   If it was clicked together in a console, nobody can review it, reproduce it or roll it back.
2. **Shift left.** Find problems as early (and cheaply) as possible: your editor -> `pre-commit` ->
   `make ci` -> the PR pipeline -> staging. A bug found in production costs 100x more.
3. **Least privilege.** Every identity gets only what it needs: the app's pod has no Kubernetes token,
   GitHub can push to *one* registry and only from `main` or an approved environment.
4. **No long-lived secrets.** GitHub authenticates to GCP with short-lived OIDC tokens (Workload
   Identity Federation). Database passwords are generated inside the cluster, never in git.
5. **Immutable artifacts.** We build the image once, identify it by its digest (`sha256:...`), and
   promote *that exact image* from staging to production.
6. **You build it, you run it.** If it is not monitored, it is not in production. Every alert links to a
   runbook.
7. **Spend like it's your own money** - in this lab it literally is. Budget alert first, cost-saver
   script at night, teardown when you're done.
