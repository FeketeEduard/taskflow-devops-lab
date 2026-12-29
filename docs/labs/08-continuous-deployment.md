# Lab 08 - Continuous deployment to GKE (OPS-108)

**Goal:** every merge to `main` is built once, deployed to staging automatically, smoke-tested, and
promoted to production after a human approves - with automatic rollback when something breaks.

---

## 1. Continuous Integration vs Delivery vs Deployment

| Term | Meaning | Here |
|---|---|---|
| Continuous **Integration** | every change is merged often and verified automatically | `ci.yml` on every PR |
| Continuous **Delivery** | every change on main is *deployable*; release is a button press | production waits for approval |
| Continuous **Deployment** | every change that passes goes live, no human in the loop | staging |

Interviewers love this question. The difference is only *who presses the button for production*.

## 2. The pipeline (`.github/workflows/cd.yml`)

```mermaid
flowchart LR
    push[push to main] --> ci[CI - same jobs as PRs]
    ci --> pub["publish: build once,<br/>push :sha, attest provenance"]
    pub --> stg["deploy-staging<br/>environment: staging"]
    stg --> appr{{"production environment:<br/>required reviewer"}}
    appr --> prd["deploy-production<br/>same digest"]
```

Key ideas:

1. **Build once, promote the same artifact.** Production gets
   `.../taskflow@sha256:<digest>` - byte-for-byte the image that passed staging. Rebuilding for prod
   would test one thing and ship another.
2. **Immutable tags + digests.** Artifact Registry refuses to overwrite a tag (`immutable_tags`);
   manifests reference the digest anyway.
3. **Provenance attestation** (`actions/attest-build-provenance`): a signed statement "this digest was
   built from commit X by workflow Y". Check it later with
   `gh attestation verify oci://<image>@<digest> --owner <you>`. This is supply-chain security
   (SLSA) - a growing topic in job ads.
4. **Environments** hold protection rules (approvers, wait timers, allowed branches) - configured in
   GitHub, not in YAML, so a PR can't remove them.
5. **One deploy script for every environment**: `scripts/ci/deploy.sh` (works on kind too). Read it:
   pin image -> ensure secret -> `kubectl diff` -> apply -> wait for rollout -> smoke test via
   port-forward -> **`kubectl rollout undo` on any failure**.
6. **`concurrency: cd-main` with `cancel-in-progress: false`** - deploys queue up; nothing gets killed
   halfway through.

## 3. Set it up

1. Lab 07 done (`gh variable list` shows the six GCP variables).
2. GitHub -> *Settings -> Environments*:
   - **New environment** `staging` -> *Deployment branches and tags*: "Selected branches" -> `main`.
   - **New environment** `production` -> same branch rule + **Required reviewers**: yourself.
     (Optional: "Prevent self-review" can't be used solo; *Wait timer* 5 min is a nice touch.)
3. Trigger it: *Actions -> CD -> Run workflow* (or merge any PR).

Watch: CI -> publish -> deploy-staging -> the run pauses with **"Review deployments"**. Look at
staging first:

```bash
kubectl -n taskflow-staging get pods
kubectl -n taskflow-staging port-forward svc/taskflow 8080:80
scripts/smoke-test.sh http://localhost:8080
```

Happy? Approve production in GitHub. Then:

```bash
kubectl -n taskflow-prod rollout history deploy/taskflow     # change-cause shows commit + actor
curl -s localhost:8081/version    # after: kubectl -n taskflow-prod port-forward svc/taskflow 8081:80
```

## 4. Watch a rollback happen

On a branch, break the app in a way unit tests won't catch: in
`k8s/overlays/staging/kustomization.yaml` change the literal to `TASKFLOW_ENVIRONMENT=prod` (not a valid
value - the app refuses to start). Merge it. The YAML is valid, so CI is green!

Watch `deploy-staging`: the new pods crash, the rollout never completes, `deploy.sh` runs
`kubectl rollout undo`, the job fails, production is never touched, and staging keeps serving from the
old pods the whole time (`maxUnavailable: 0`). Revert the change with a new PR.

Why does the rollback restore the *old config* too? Because the ConfigMap comes from a kustomize
`configMapGenerator`: its name contains a hash of its content (`taskflow-config-4dk9gcdbt9`). New
content = new name = the Deployment's pod template changes = a rolling update; the old ReplicaSet still
points at the old ConfigMap. With a plain ConfigMap, the change would be invisible until pods restart -
and `rollout undo` would bring pods back with the *broken* config.

Questions: Which layer saved you - tests, CI, or the deploy script? How could CI have caught it earlier?
(Hint: a unit test that reads every overlay's `configMapGenerator` literals and feeds them to
`Settings(...)` - write it! Solution in `docs/SOLUTIONS.md`.)

## 5. GitOps - the pull-based alternative (optional, on kind)

Our CD **pushes** changes into the cluster from GitHub. **GitOps** tools (Argo CD, Flux) run *inside*
the cluster and **pull**: they watch git and continuously make the cluster match it.

| Push (cd.yml) | Pull (Argo CD) |
|---|---|
| CI needs cluster credentials | cluster needs only read access to git |
| drift stays until the next deploy | drift is reverted automatically (self-heal) |
| simple, one tool | another system to run, but great visibility (UI) |

Try it on kind - instructions are at the top of `argocd/application.yaml`. Then do
`kubectl -n taskflow scale deploy/taskflow --replicas=1` and watch Argo CD put it back to 2.
Compare with `scripts/chaos/fix.sh`, which has to undo drift by hand.

## 6. Deployment strategies (concepts)

- **Rolling update** (what we do): replace pods a few at a time. Cheap, slight version mix during rollout.
- **Blue/green**: run the new version next to the old one, switch traffic at once, switch back instantly.
  Double the resources during the switch.
- **Canary**: send 5 % of traffic to the new version, watch error rate/latency, then increase. Needs
  traffic splitting (Gateway API, a service mesh, or Argo Rollouts). The Prometheus queries from lab 06
  are exactly what an automated canary analysis checks.

## Done when

- [ ] a merge to main reached staging automatically and production after your approval
- [ ] you saw an automatic rollback in the logs
- [ ] you can explain build-once/promote, digests, environments and push vs pull deployment
