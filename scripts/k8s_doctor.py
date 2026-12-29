#!/usr/bin/env python3
"""k8s-doctor: find unhealthy pods and explain the most likely cause.

Your first ops tool. It wraps `kubectl ... -o json` (machine-readable output)
instead of scraping the human-readable tables - always do that in scripts,
table formats change between versions, JSON fields don't.

    python3 scripts/k8s_doctor.py                  # namespace "taskflow"
    python3 scripts/k8s_doctor.py -n taskflow-prod
    python3 scripts/k8s_doctor.py --all-namespaces

Exit code 1 when problems are found, so it can gate a pipeline step.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from dataclasses import dataclass

HINTS = {
    "CrashLoopBackOff": "The container starts and dies repeatedly. Read the logs of the PREVIOUS run: "
    "kubectl logs <pod> --previous",
    "ImagePullBackOff": "The image cannot be pulled: wrong name/tag, missing registry permission, "
    "or the image was never pushed. kubectl describe pod <pod> shows the exact error.",
    "ErrImagePull": "Same family as ImagePullBackOff - check image name, tag and registry access.",
    "CreateContainerConfigError": "A referenced ConfigMap/Secret (or a key in it) does not exist.",
    "OOMKilled": "The container used more memory than its limit and the kernel killed it. "
    "Raise resources.limits.memory or fix the memory leak.",
    "Unschedulable": "No node has enough free CPU/memory (or matching labels/taints). "
    "Check requests vs. `kubectl describe nodes`.",
    "NotReady": "Running but failing its readiness probe, so it gets no traffic. "
    "kubectl describe pod <pod> -> Events shows the probe failure.",
    "NoEndpoints": "The Service selects no ready pods: label mismatch or all pods NotReady. "
    "Compare `kubectl get svc <svc> -o yaml` selector with the pod labels.",
}


@dataclass
class Finding:
    namespace: str
    obj: str
    problem: str
    detail: str


def kubectl_json(args: list[str]) -> dict:
    result = subprocess.run(["kubectl", *args, "-o", "json"], capture_output=True, text=True, check=False)
    if result.returncode != 0:
        sys.exit(f"kubectl failed: {result.stderr.strip()}")
    return json.loads(result.stdout)


def check_pods(scope: list[str]) -> list[Finding]:
    findings: list[Finding] = []
    for pod in kubectl_json(["get", "pods", *scope])["items"]:
        ns, name = pod["metadata"]["namespace"], pod["metadata"]["name"]
        status = pod.get("status", {})
        if status.get("phase") == "Succeeded":
            continue  # finished Jobs are fine
        for cond in status.get("conditions", []):
            if cond.get("reason") == "Unschedulable":
                findings.append(Finding(ns, name, "Unschedulable", cond.get("message", "")))
        for cs in status.get("containerStatuses", []):
            waiting = cs.get("state", {}).get("waiting")
            last = cs.get("lastState", {}).get("terminated", {})
            if waiting and waiting.get("reason") in HINTS:
                findings.append(Finding(ns, name, waiting["reason"], waiting.get("message", "")[:120]))
            if last.get("reason") == "OOMKilled":
                findings.append(Finding(ns, name, "OOMKilled", f"restarts={cs.get('restartCount', 0)}"))
            if cs.get("state", {}).get("running") and not cs.get("ready"):
                findings.append(Finding(ns, name, "NotReady", f"container {cs['name']}"))
    return findings


def check_services(scope: list[str]) -> list[Finding]:
    findings: list[Finding] = []
    slices = kubectl_json(["get", "endpointslices", *scope])["items"]
    ready_by_service: dict[tuple[str, str], int] = {}
    for es in slices:
        svc = es["metadata"].get("labels", {}).get("kubernetes.io/service-name")
        if not svc:
            continue
        key = (es["metadata"]["namespace"], svc)
        ready = sum(1 for ep in es.get("endpoints") or [] if ep.get("conditions", {}).get("ready"))
        ready_by_service[key] = ready_by_service.get(key, 0) + ready
    for svc in kubectl_json(["get", "services", *scope])["items"]:
        ns, name = svc["metadata"]["namespace"], svc["metadata"]["name"]
        if not svc["spec"].get("selector") or name == "kubernetes":
            continue
        if ready_by_service.get((ns, name), 0) == 0:
            findings.append(Finding(ns, f"svc/{name}", "NoEndpoints", "0 ready endpoints"))
    return findings


def main() -> int:
    parser = argparse.ArgumentParser(description="Explain why pods and services are unhealthy.")
    parser.add_argument("-n", "--namespace", default="taskflow")
    parser.add_argument("-A", "--all-namespaces", action="store_true")
    args = parser.parse_args()

    if not shutil.which("kubectl"):
        sys.exit("kubectl not found on PATH")
    scope = ["--all-namespaces"] if args.all_namespaces else ["-n", args.namespace]
    findings = check_pods(scope) + check_services(scope)

    if not findings:
        print(f"Healthy: no problems found in {'all namespaces' if args.all_namespaces else args.namespace}")
        return 0

    print(f"{'NAMESPACE':<18} {'OBJECT':<45} {'PROBLEM':<26} DETAIL")
    for f in findings:
        print(f"{f.namespace:<18} {f.obj:<45} {f.problem:<26} {f.detail}")
    print("\nWhat to look at:")
    for problem in sorted({f.problem for f in findings}):
        print(f"  - {problem}: {HINTS.get(problem, '')}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
