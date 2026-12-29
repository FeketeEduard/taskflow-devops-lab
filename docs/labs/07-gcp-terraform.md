# Lab 07 - GCP with Terraform, without burning your credits (OPS-107)

**Goal:** create the cloud infrastructure (network, GKE cluster, container registry, keyless GitHub
access, budget alert) with Terraform, understand every resource, and know exactly how to stop paying.

---

## 0. Cost guardrails FIRST

A cloud engineer's first habit: **know what something costs before you create it, and set an alarm.**

### What this lab costs (estimates - verify in *Billing -> Reports* after day one)

| Resource | Price driver | Approx. if left on 24/7 |
|---|---|---|
| GKE control plane (zonal) | $0.10/h, but the **GKE free tier** credits $74.40/month = one zonal or Autopilot cluster per billing account | **$0** (one cluster only!) |
| 2 x e2-medium **Spot** nodes | on-demand ~$25-27/month each; Spot is typically 60-90 % cheaper, price varies | ~$6-20 |
| Node boot disks 2 x 30 GB pd-balanced | ~$0.10-0.11 per GB-month | ~$6-7 |
| PostgreSQL disks (2 x 2 GB) | same | < $1 |
| Cloud NAT | ~$0.0014 per VM-hour + $0.045/GB processed | ~$2-3 |
| Artifact Registry | first 0.5 GB free; cleanup policy keeps 5 images | ~$0 |
| Cloud Logging | first 50 GiB/project/month free | ~$0 |
| **Total** | | **~$15-30 / month 24/7, ~$5-12 if you pause nodes when not studying** |

What we deliberately **avoid**, and why:

- **Regional clusters** - not covered by the free tier ($73/month for the control plane alone).
- **Service type `LoadBalancer` / Ingress / Gateway** - each external load balancer costs ~$18+/month.
  We use `kubectl port-forward` instead. (Creating one for an hour to learn is fine - delete it after.)
- **Cloud SQL** - the realistic choice for a company, but the smallest instance runs 24/7. We run
  PostgreSQL in the cluster for learning.
- **GKE Managed Prometheus / VPC flow logs** - per-sample/per-GB charges. Turned off in `gke.tf`/`network.tf`.

### The three switches you must know

```bash
make gcp-pause                    # nodes -> 0  (stop paying for VMs; disks + config stay)
make gcp-resume                   # nodes -> 2  (3-5 minutes)
scripts/gcp/teardown.sh           # terraform destroy: everything gone, costs drop to ~0
```

And the **budget alert** (`terraform/budget.tf`) e-mails you at 50/90/100 % of the monthly amount.
Note `credit_types_treatment = "EXCLUDE_ALL_CREDITS"`: while you are on free credits your *net* cost is
$0, so a normal budget would never warn you - this one tracks how fast you burn the credits.

> A budget **alerts**; it does not **stop** anything. (You can automate stopping with Pub/Sub + a Cloud
> Function - a nice stretch project.)

## 1. Project setup

In the Google Cloud console (or with gcloud):

```bash
gcloud auth login
gcloud projects create taskflow-lab-$RANDOM --name="TaskFlow Lab"     # note the ID it printed
gcloud billing accounts list                                            # the one with your credits
gcloud billing projects link <PROJECT_ID> --billing-account <BILLING_ACCOUNT_ID>
```

Then:

```bash
scripts/gcp/bootstrap.sh <PROJECT_ID>
```

It enables the base APIs, logs in Application Default Credentials (what Terraform uses), creates a
**versioned** GCS bucket for the Terraform state, and writes `terraform/backend.hcl` and
`terraform/terraform.tfvars`. Edit `terraform.tfvars`: set `github_owner`, `github_repo` and
`billing_account_id`.

## 2. Terraform in 10 minutes

```hcl
resource "google_artifact_registry_repository" "images" {   # resource TYPE + local NAME
  location      = var.region                                  # input variable
  repository_id = "taskflow"
}

output "artifact_registry" {                                  # value printed after apply
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}
```

- **Declarative:** you describe the *end state*; Terraform computes the steps (create/update/delete).
- **State** (`terraform.tfstate`) maps your code to real resources. It lives in the GCS bucket:
  shared, versioned, and **locked** during `apply` so two people can't corrupt it. It can contain
  sensitive values - never commit it (see `.gitignore`).
- **Plan before apply:** `terraform plan` is your code review against reality. Read it every time.
  `+` create, `~` update in place, `-/+` **replace** (destroy and recreate - dangerous for databases!).
- **Lock file** `.terraform.lock.hcl`: records exact provider versions + checksums. **Commit it** after
  your first `terraform init` (like `requirements.txt` for Python).
- **Drift:** someone changes a resource in the console -> the next plan wants to change it back. We use
  `lifecycle { ignore_changes = [node_count] }` on purpose, because `cost-saver.sh` resizes the pool.

## 3. What gets created - read each file

| File | Resources | The decision behind it |
|---|---|---|
| `apis.tf` | `google_project_service` x 9 | APIs must be enabled before use |
| `network.tf` | VPC, subnet with secondary ranges, Cloud Router + NAT, IAP SSH firewall rule | own VPC instead of `default` (which allows too much); **private nodes** reach the internet via NAT but are unreachable from it; SSH only via Identity-Aware Proxy, never `0.0.0.0/0` |
| `gke.tf` | node service account, cluster, node pool | **zonal** (free tier); Dataplane V2 (enforces NetworkPolicy); Workload Identity; no client certificates; release channel REGULAR (auto-patching); dedicated node SA with a minimal role (not the default "Editor"); Spot VMs; Shielded nodes; COS image |
| `artifact_registry.tf` | Docker repo + reader binding | **immutable tags**; cleanup policies keep you inside the free 0.5 GB |
| `github_oidc.tf` | Workload Identity pool + provider, deployer SA, IAM bindings | see section 5 |
| `budget.tf` | billing budget | alerts at 50/90/100 % + forecast |
| `outputs.tf` | - | values for the CD pipeline |

Static checks run in CI on every PR: `terraform fmt`, `validate`, `tflint`, and **Checkov**. Look for
`# checkov:skip=...` comments in `gke.tf`: every policy exception is written next to the resource with
its reason. Reviewers can challenge them - that is how security exceptions should work.

## 4. Apply

```bash
cd terraform
terraform init -backend-config=backend.hcl
terraform plan -out tfplan            # read it. How many resources? Anything replaced?
terraform apply tfplan                # ~10-15 minutes, mostly the cluster
git add .terraform.lock.hcl && git commit -m "infra: lock provider versions"   # on a branch + PR!
cd ..

eval "$(terraform -chdir=terraform output -raw get_credentials)"
kubectl get nodes -o wide             # 2 nodes, no EXTERNAL-IP (private)
```

Look around in the console: *Kubernetes Engine*, *Artifact Registry*, *IAM -> Workload Identity
Federation*, *VPC network*, *Billing -> Budgets*.

## 5. Workload Identity Federation - keyless CI/CD

```mermaid
sequenceDiagram
    participant J as GitHub Actions job
    participant GH as GitHub OIDC issuer
    participant STS as Google STS
    participant IAM as IAM Credentials
    participant GCP as Artifact Registry / GKE
    J->>GH: give me an OIDC token (id-token: write)
    GH-->>J: signed JWT: repo=you/taskflow-devops-lab, sub=repo:...:environment:staging
    J->>STS: exchange this JWT
    STS->>STS: issuer trusted? attribute_condition true?
    STS-->>J: federated token
    J->>IAM: impersonate github-deployer@...
    IAM-->>J: access token (valid ~1 hour)
    J->>GCP: push image / kubectl apply
```

The old way was a JSON service-account key in a GitHub secret: valid **forever**, copy-pasteable, and
the #1 source of cloud breaches from CI. Here nothing long-lived exists.

Our `attribute_condition` accepts tokens only from **your repo** AND only from **`main`** or a job in
a GitHub **environment**. A workflow on a PR branch - even one an attacker modified - cannot get GCP
credentials. That's defense in depth on top of branch protection.

## 6. Monitoring on GKE

```bash
make monitoring        # same script as on kind - that's the point of Kubernetes
```

The node pool has 2 x e2-medium (2 vCPU / 4 GB each). If pods stay `Pending`, run
`kubectl describe pod <pod>` - you'll see "Insufficient cpu/memory". Options: scale the pool
(`NODES=3 make gcp-resume`), or reduce requests in `k8s/monitoring/helm-values.yaml`.

## 7. Connect GitHub to GCP

```bash
scripts/gcp/github-config.sh      # sets GitHub repository VARIABLES from terraform outputs
gh variable list
```

No secrets - Workload Identity needs only *public* identifiers. Continue in
[lab 08](08-continuous-deployment.md).

## 8. End of the day

```bash
make gcp-pause
```

When you finish the whole course (or take a break of more than a few days): `scripts/gcp/teardown.sh`.
You can always recreate everything with `terraform apply` - that's the superpower of IaC.

## Exercises

1. `terraform plan` after changing `machine_type` to `e2-standard-2`. Is the node pool updated in place
   or replaced? Why does that matter? (Don't apply.)
2. Change `node_count` in `terraform.tfvars` and plan. Why is there no change? (`ignore_changes`.)
3. In the console, add a label to the cluster by hand. Run `terraform plan`. That's drift.
4. `terraform state list` and `terraform state show google_container_cluster.main`.
5. Stretch: convert `network.tf` into a reusable module in `terraform/modules/network`.

## Done when

- [ ] budget alert exists and you know the pause/resume/teardown commands by heart
- [ ] `kubectl get nodes` works against GKE
- [ ] you can draw the WIF flow on a whiteboard and explain the attribute condition
