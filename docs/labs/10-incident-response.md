# Lab 10 - On-call drill: incident response (OPS-110)

**Goal:** practise the loop you'll run at 3 AM: an alert fires or users complain -> find what's wrong
-> mitigate -> fix -> write it up. The incident simulator breaks the cluster in nine different ways.

Works on kind (free) - and on GKE with `NAMESPACE=taskflow-staging`.

---

## 1. Mindset

1. **Mitigate first, root-cause later.** Users don't care why; they care that it works. A rollback that
   restores service in 2 minutes beats a perfect fix in 2 hours.
2. **What changed?** Most incidents follow a change: a deploy, a config edit, a dependency, traffic.
   `kubectl rollout history`, the CD run list, recent PRs.
3. **Observe, don't guess.** Dashboards and alerts tell you *what*; `describe`, logs and events tell
   you *why*.
4. **One change at a time,** and write down what you did and when (that becomes the timeline).
5. **Blameless.** The postmortem asks "how did the system allow this?", not "who did it?".

## 2. The toolbox

```bash
NS=taskflow
kubectl -n $NS get pods -o wide                       # STATUS, RESTARTS, READY, NODE
kubectl -n $NS describe pod <pod>                     # Events at the bottom!
kubectl -n $NS logs <pod> --previous                  # why did the last container die?
kubectl -n $NS get events --sort-by=.lastTimestamp | tail -20
kubectl -n $NS get endpointslices                     # does the Service have ready endpoints?
kubectl -n $NS rollout history deploy/taskflow
kubectl -n $NS get deploy taskflow -o yaml | less     # compare with git: what's different?
kubectl -n $NS top pods
kubectl -n $NS get networkpolicy
python3 scripts/k8s_doctor.py -n $NS                  # our own first-aid script
kubectl diff -k k8s/overlays/local                    # live cluster vs git: shows drift!
```

Plus Grafana (lab 06) and `scripts/smoke-test.sh`.

## 3. Play

Have the app running on kind (`make kind-up`), ideally with monitoring (`make monitoring`), a
port-forward and some traffic (`make load URL=http://localhost:8080`).

```bash
make chaos                         # breaks ONE random thing, doesn't tell you what
```

Now investigate. Rules:
- Don't open `scripts/chaos/break.sh` (that's reading the answer key).
- Write down: symptom -> what you checked -> what you found -> how you mitigated.
- Fix it with kubectl the way you would in production (rollback, re-apply from git, patch...).
- Then check yourself: `scripts/chaos/break.sh reveal`.
- Reset with `make fix` and go again. There are 9 scenarios; do them all. Time yourself.

Some scenarios break the service completely, some only partly, and some don't hurt users at all -
deciding *how urgent* an incident is, is part of the job.

## 4. Runbooks

Every alert's `runbook` annotation points here. A runbook is a first-responder checklist, written in
calm daylight for someone woken up at night.

### TaskflowDown

*Prometheus can't scrape any TaskFlow instance for 1 minute.*

1. `kubectl -n <ns> get pods` - are API pods Running and Ready?
2. If pods are fine: is Prometheus allowed to reach them? (`kubectl get networkpolicy`, ServiceMonitor
   labels vs Service labels)
3. If pods crash: `describe` + `logs --previous`.
4. Mitigate: `kubectl rollout undo deploy/taskflow` if it started after a deploy.

### TaskflowHighErrorRate

*More than 5 % of requests return 5xx for 2 minutes.*

1. Grafana: which **route** and which **status**? All routes or one? Since when? Did it start at a deploy?
2. `kubectl logs deploy/taskflow | grep '"status": 5'` - error details, request ids.
3. Is the database healthy? (`/readyz`, `kubectl get pods -l app.kubernetes.io/name=postgres`)
4. Any config/env change? `kubectl get deploy taskflow -o yaml | grep -A20 env`
5. Mitigate: rollback the last change. Fix forward only if the cause is obvious and small.

### TaskflowHighLatency

*p95 latency above 500 ms for 5 minutes.*

1. Grafana "Slowest routes": one route or all? Correlates with traffic (load) or with a deploy?
2. `kubectl top pods` - CPU at the limit (throttling)? HPA at max replicas?
3. Database slow? (`kubectl exec postgres-0 -- psql -U taskflow -c "select * from pg_stat_activity"`)
4. Mitigate: scale out, rollback, or reduce load.

### TaskflowPodRestarting

*A pod restarted more than twice in 15 minutes.*

1. `kubectl describe pod` -> *Last State: Terminated, Reason: ...* (`OOMKilled`? `Error`? exit code?)
2. `kubectl logs <pod> --previous`
3. Liveness probe failing? (Events: "Liveness probe failed")
4. OOMKilled -> compare memory usage (`kubectl top`, Grafana) with `limits.memory`.

### TaskflowNoReadyPods

*Zero available API pods for 2 minutes - full outage.*

1. `kubectl get pods` - Pending? CrashLoopBackOff? ImagePullBackOff? Running but not Ready?
2. Pending -> `describe` shows scheduling errors (resources, taints).
3. Not Ready -> readiness probe -> `/readyz` -> usually the database or the network path to it.
4. Mitigate first: `kubectl rollout undo`, or restore the previous config from git.

## 5. Postmortem template

Write one for your favourite incident (`docs/postmortems/YYYY-MM-DD-title.md`):

```markdown
# <Title> - <date>
## Summary          (2-3 sentences: what happened, impact, duration)
## Impact           (who/what was affected, how many requests failed, for how long)
## Timeline         (UTC; detection, each action, mitigation, resolution)
## Root cause       (the technical cause AND why the system allowed it)
## What went well / what went badly / where we got lucky
## Action items     (owner + date; prevent, detect faster, mitigate faster)
```

Good action items are specific: "add a CI test that validates overlay config values" beats "be more
careful".

## Done when

- [ ] you solved all 9 scenarios (and know which ones did NOT affect users)
- [ ] you used `kubectl diff` to spot drift at least once
- [ ] you wrote one postmortem
