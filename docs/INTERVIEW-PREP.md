# Interview prep (OPS-112)

Junior DevOps/cloud interviews mix three things: **concepts** ("what is a readiness probe?"),
**scenarios** ("a pod is in CrashLoopBackOff, what do you do?") and **your project** ("walk me through
something you built"). This repo covers all three - if you've done the labs, you have real answers.

Answer style that works: *definition in one sentence -> why it matters -> a concrete example from your
project.*

---

## Your project, in 60 seconds

> "I built a complete delivery platform for a small Python API: hash-locked dependencies, a hardened
> multi-stage image, a GitHub Actions pipeline with nine gates - tests with a coverage gate,
> integration tests against real PostgreSQL, SAST, secret scanning, dependency audit, Trivy image
> scanning, policy-as-code for the Dockerfile, Kubernetes manifests and Terraform, and security linting
> of the workflows themselves. Merges deploy automatically to a GKE staging namespace and to production
> after an approval, by image digest, with a smoke test and automatic rollback. Infrastructure is
> Terraform with keyless GitHub-to-GCP auth via Workload Identity Federation. Monitoring is Prometheus
> and Grafana with tested alert rules and runbooks. I also seeded ten vulnerable pull requests and nine
> incident scenarios to practise reviewing and debugging."

### CV bullets (pick 3-4, adapt numbers to what you actually did)

- Built a CI/CD pipeline in GitHub Actions with 9 quality and security gates (pytest/coverage, Bandit,
  CodeQL, gitleaks, pip-audit, Trivy, Checkov, kubeconform, actionlint/zizmor); all actions SHA-pinned.
- Deployed a containerised API to GKE with Kustomize overlays, Pod Security Admission, NetworkPolicies,
  HPA and PDB; zero-downtime rolling updates with automated smoke tests and rollback.
- Provisioned GCP infrastructure with Terraform (private GKE nodes, Cloud NAT, Artifact Registry
  cleanup policies, budget alerts) and replaced service-account keys with Workload Identity Federation.
- Implemented Prometheus/Grafana monitoring (RED dashboards, unit-tested alert rules, runbooks) and
  practised incident response on nine failure scenarios.
- Kept a learning environment under ~$15/month using the GKE free tier, Spot VMs and scripted
  scale-to-zero.

## Concepts - questions and where your answer lives

### Containers
- **Image vs container?** Image = read-only template (layers); container = a running instance with
  its own writable layer.
- **Why multi-stage builds?** Smaller image, no build tools in production, fewer CVEs. -> `Dockerfile`
- **Why not run as root?** Limits damage after a compromise; Kubernetes can enforce it. -> `USER 10001`
- **How do you make builds fast?** Order layers from least to most frequently changing; cache. -> lab 03
- **CMD vs ENTRYPOINT; shell vs exec form?** Exec form makes your process PID 1 and receive signals. -> lab 03 E4

### Kubernetes
- **Deployment vs StatefulSet?** Stateless interchangeable pods vs stable identity + own volume. -> `k8s/`
- **Liveness vs readiness vs startup probes?** Restart vs remove-from-traffic vs grace period. Why the
  liveness probe must not check the DB. -> lab 05, incident `db-down`
- **Requests vs limits?** Scheduling reservation vs ceiling; OOMKilled vs throttling. -> incident `oom`
- **How does a Service find pods?** Label selector -> EndpointSlices. -> incident `no-endpoints`
- **How do you do a zero-downtime deploy?** Rolling update, `maxUnavailable: 0`, readiness, preStop,
  graceful shutdown, PDB.
- **How do you store secrets?** Secrets mounted as files, generated in-cluster, never in git; next
  level: Secret Manager + External Secrets Operator.
- **What is a NetworkPolicy?** Pod-level firewall; default deny + explicit allows. -> lab 05 E7
- **Debug a CrashLoopBackOff?** `describe` (events, last state, exit code) -> `logs --previous` ->
  config/env diff -> `rollout undo`. -> lab 10

### CI/CD
- **CI vs continuous delivery vs continuous deployment?** -> lab 08 table
- **How do you secure a pipeline?** SHA-pinned actions, least-privilege `permissions`, no
  `pull_request_target` with checkout, env vars instead of `${{ }}` in scripts, OIDC instead of
  long-lived keys, branch protection. -> lab 04 + challenge 7
- **Why build once and promote by digest?** Production runs exactly what was tested. -> `cd.yml`
- **What do you do when the pipeline is red?** Read the failing step's log, reproduce locally
  (`make ci`), fix forward or revert.
- **Flaky test?** Fix or quarantine with a ticket, never delete silently. -> challenge 10

### Cloud / Terraform
- **What is Terraform state and why remote?** Mapping code -> real resources; shared, versioned, locked.
- **plan shows `-/+`?** Replacement - dangerous for stateful resources; read plans carefully.
- **How does GitHub authenticate to GCP without a key?** Workload Identity Federation (OIDC token
  exchange + attribute condition). -> lab 07 diagram
- **How do you control cloud costs?** Budgets with alerts, right-sizing from metrics, Spot, scale to
  zero, cleanup policies, free tiers, tagging/labels for attribution. -> lab 07 table
- **Zonal vs regional cluster?** Availability vs cost (free tier covers one zonal cluster).

### Monitoring
- **Metrics vs logs vs traces?** Aggregated numbers vs events vs request paths.
- **RED and USE?** Rate/Errors/Duration for services; Utilization/Saturation/Errors for resources.
- **Why p95/p99 instead of averages?** Averages hide the slow requests users feel.
- **What is cardinality?** Series count = label value combinations; never user ids in labels.
- **SLI/SLO/error budget?** -> lab 06 section 6
- **What makes a good alert?** Actionable, symptom-based, has a `for:`, links to a runbook, tested.

### Security
- **OWASP Top 10 / API Top 10 examples?** Injection (#1), IDOR/BOLA (#8, #9), secrets (#2),
  deserialization (#3) - you have a concrete story for each.
- **SAST vs DAST vs SCA?** Code patterns vs running app vs dependencies. Which ones did your pipeline
  have? (SAST: Bandit/CodeQL; SCA: pip-audit/dependency review/Trivy; DAST: not yet - OWASP ZAP is
  the next step.)
- **A secret was committed. What now?** Rotate first, then clean history, then find out how it got
  past the hooks.
- **Supply chain attacks?** The March 2026 trivy-action tag hijack -> SHA pinning, checksums,
  provenance attestations, least privilege.

## Scenario questions to practise out loud

1. "Users say the app is slow since this morning." (-> what changed? latency by route, saturation, DB)
2. "Your deploy succeeded but the error rate doubled." (-> rollback first, then investigate)
3. "We need to give a contractor access to the cluster." (-> IAM + RBAC, least privilege, time-boxed)
4. "Our cloud bill doubled last month." (-> billing reports by service/label, idle resources, LBs, logs)
5. "Design CI/CD for a new microservice." (-> draw this repo's pipeline)
6. "A developer needs root in a production pod to debug." (-> challenge 5: `kubectl debug`, break-glass)

## Certifications worth considering later

Google Associate Cloud Engineer (you already use GCP), then CKA (Certified Kubernetes Administrator) -
the CKA is hands-on in a terminal, exactly like labs 05 and 10. HashiCorp Terraform Associate is
quick once lab 07 feels easy.
