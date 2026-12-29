# Lab 05 - Kubernetes on your laptop (OPS-105)

**Goal:** run TaskFlow on a real (local) Kubernetes cluster, understand every object it uses, and
practise the day-to-day operations: deploy, inspect, scale, roll out, roll back, drain a node.

Everything here is free (kind runs Kubernetes nodes as Docker containers). The exact same manifests
go to GKE in lab 08.

---

## 1. Start

```bash
make kind-up          # = scripts/kind-up.sh  (read it - 60 lines)
```

It creates a 3-node cluster (`kind/cluster.yaml`), installs metrics-server, builds the image, loads it
into the nodes (no registry needed), creates the database secret, applies `k8s/overlays/local` and
waits for the rollout.

```bash
kubectl get nodes -o wide
kubectl -n taskflow get all
kubectl -n taskflow port-forward svc/taskflow 8080:80     # leave running
scripts/smoke-test.sh http://localhost:8080                 # in another terminal
```

> **If kind fails on a recent kind version:** Kubernetes 1.35+ needs cgroup v2. WSL2 with a recent
> kernel uses cgroup v2 by default; check with `stat -fc %T /sys/fs/cgroup` (should print `cgroup2fs`).

## 2. What did we just deploy? (open the files as you read)

```mermaid
flowchart LR
    svc["Service taskflow<br/>(stable IP + DNS)"] --> p1["Pod api"] & p2["Pod api"]
    dep["Deployment taskflow"] -.manages.-> rs["ReplicaSet"] -.manages.-> p1 & p2
    hpa["HPA 2..5 pods<br/>CPU 70%"] -.scales.-> dep
    p1 & p2 -->|5432| pg["Pod postgres-0"]
    sts["StatefulSet postgres"] -.manages.-> pg --- pvc[("PVC data-postgres-0<br/>2 Gi disk")]
    cm["ConfigMap taskflow-config"] -.env.-> p1
    sec["Secret taskflow-db"] -.files.-> p1 & pg
```

| Object | File | Why it exists |
|---|---|---|
| Namespace (PSA `restricted`) | `k8s/overlays/*/namespace.yaml` | Isolation per environment; Pod Security Admission **rejects** privileged/root pods at the API. |
| Deployment | `k8s/base/deployment.yaml` | Keeps N identical stateless pods running; rolling updates; rollback history. |
| Service | `k8s/base/service.yaml` | Pods come and go (new IPs); the Service is the stable name `taskflow`. |
| ConfigMap | `configMapGenerator` in `k8s/base/kustomization.yaml` | Non-secret settings, injected as env vars. The generated name has a content hash, so a config change triggers a rollout (and a rollback restores the old config). |
| Secret | created by `scripts/k8s/ensure-db-secret.sh` | Random password, generated in-cluster, mounted as files. **Never in git.** |
| ServiceAccount | `k8s/base/serviceaccount.yaml` | Own identity; `automountServiceAccountToken: false` - the app never needs the K8s API, so it gets no token to steal. |
| HPA | `k8s/base/hpa.yaml` | Adds pods when CPU > 70 % of the request. |
| PodDisruptionBudget | `k8s/base/pdb.yaml` | During node maintenance, at least 1 API pod must stay up. |
| NetworkPolicy | `k8s/base/networkpolicy.yaml` | Default deny; then allow DNS, API -> Postgres:5432, Prometheus -> API:8000. |
| StatefulSet + PVC | `k8s/postgres/` | A database needs a stable identity and its own disk that survives restarts. |

### The details that separate juniors from seniors

**Probes** (in the Deployment):

| Probe | Endpoint | If it fails... | Common mistake |
|---|---|---|---|
| startup | `/healthz` | liveness waits (up to 60 s) | none -> slow apps get killed while booting |
| liveness | `/healthz` (no DB!) | container is **restarted** | checking the DB here: DB blip -> all pods restart -> outage gets worse |
| readiness | `/readyz` (checks DB) | pod removed from the Service, not restarted | missing -> traffic hits pods that can't serve |

**Resources:** `requests` = what the scheduler reserves (placement); `limits` = ceiling. Memory over
the limit -> the kernel kills the container (`OOMKilled`). CPU over the limit -> throttled.

**Security context:** non-root UID 10001, read-only root filesystem (writable `/tmp` emptyDir), all
Linux capabilities dropped, no privilege escalation, seccomp `RuntimeDefault`.

**Graceful shutdown:** `preStop: sleep 5` gives the Service time to stop routing to the pod before
uvicorn receives `SIGTERM`; `maxUnavailable: 0` keeps full capacity during rollouts.

## 3. kubectl - the 20 commands you'll use every day

```bash
k() { kubectl -n taskflow "$@"; }          # put this in ~/.bashrc, or use: kubectl config set-context --current --namespace taskflow

k get pods -o wide                         # where is each pod running?
k describe pod <pod>                       # Events at the bottom = the first place to look
k logs deploy/taskflow -f                  # follow logs (one pod of the deployment)
k logs <pod> --previous                    # logs of the crashed previous container
k exec -it postgres-0 -- psql -U taskflow  # SQL shell (try: \dt  then  select * from tasks;)
k get events --sort-by=.lastTimestamp
k top pods                                 # CPU/memory (metrics-server)
k get endpointslices                       # which pod IPs is the Service sending to?
k rollout status deploy/taskflow
k rollout history deploy/taskflow
k rollout undo deploy/taskflow
k scale deploy/taskflow --replicas=4
k get deploy taskflow -o yaml | less       # the live object (incl. status)
kubectl explain deployment.spec.strategy   # built-in docs for any field
kubectl api-resources                      # every object type the cluster knows
k9s                                        # terminal UI - press ? for help, :pods, :svc, l for logs
```

## 4. Exercises (do them all - this is the job)

**E1 - self-healing.** `k delete pod <one api pod>`. Watch `k get pods -w`. What recreated it?

**E2 - scaling.** `k scale deploy/taskflow --replicas=4`, then look at `k get hpa`. A minute later the
HPA scales back to its own decision. Why? (Who "owns" the replica count when an HPA exists?)

**E3 - rolling update + rollback.**
```bash
docker build -t taskflow:v2 --build-arg APP_VERSION=v2 . && kind load docker-image taskflow:v2 --name taskflow
k set image deploy/taskflow api=taskflow:v2
k rollout status deploy/taskflow ; curl -s localhost:8080/version     # restart the port-forward if needed
k rollout history deploy/taskflow
k rollout undo deploy/taskflow
```

**E4 - a bad release is harmless.** `k set image deploy/taskflow api=taskflow:does-not-exist`. Is the
service down? (`curl`, `k get pods`). Why not? (`maxUnavailable: 0` + readiness.) Then undo.

**E5 - autoscaling under load.** `make load URL=http://localhost:8080 RPS=150` (and/or
`make k6 URL=http://localhost:8080`), watch `k get hpa -w` and `k top pods`.

**E6 - drain a node like during an upgrade.**
```bash
kubectl get pods -n taskflow -o wide              # which node has API pods?
kubectl drain taskflow-worker --ignore-daemonsets --delete-emptydir-data
kubectl get pods -n taskflow -o wide              # where did they go? did the service stay up?
kubectl uncordon taskflow-worker
```
Where did `postgres-0` go and what happened to its disk? (kind's local-path storage is bound to a
node - discuss why cloud disks behave differently.)

**E7 - NetworkPolicy in action.**
```bash
kubectl run attacker -n taskflow --rm -it --image=busybox:1.37 --restart=Never -- sh
# inside:  nc -zv -w 2 postgres 5432      -> blocked (only API pods may connect)
#          wget -qO- -T 2 http://taskflow/healthz -> allowed (same namespace may reach the API)
```
Note: the namespace is PSA `restricted`, so the plain busybox pod may be *rejected*. Read the error -
which security settings does it want? Add them with `--overrides` or run the test in the `default`
namespace and explain the difference in the result.

**E8 - kustomize.** `kustomize build k8s/overlays/production | less`. Find every difference from
`local` (namespace, docs disabled, maxReplicas, ConfigMap hash). How does `images:` work? Change a
literal in `k8s/overlays/local/kustomization.yaml`, re-apply, and watch a rollout start by itself. Then
`kubectl -n taskflow get configmaps` - old ones pile up. Who should clean them? (`kubectl apply --prune`,
or Argo CD's prune.)

**E9 - the doctor.** `python3 scripts/k8s_doctor.py` on a healthy cluster, then after E4 (before the
undo). Read the script - it parses `kubectl ... -o json`.

**E10 - backup and restore.**
```bash
make backup                                     # backups/taskflow-taskflow-<time>.sql.gz
k exec -it postgres-0 -- psql -U taskflow -c 'delete from tasks;'
gunzip -c backups/<file>.sql.gz | k exec -i postgres-0 -- psql -U taskflow -d taskflow
```

## 5. Clean up

`make kind-down` (or keep it for labs 06 and 10).

## Done when

- [ ] you can explain the difference between liveness and readiness, requests and limits, Deployment and StatefulSet
- [ ] E3, E4, E6 done; you used `describe`, `logs --previous` and `get events` on your own
- [ ] you restored a backup
