"""Ops scripts deserve tests too.

k8s_doctor normally calls kubectl. Here we replace that call with canned JSON
(a "fake" / "mock"), so the logic is tested without any cluster. This is the
standard trick for testing anything that talks to the outside world.
"""

import importlib.util
import sys
from pathlib import Path
from types import ModuleType

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "k8s_doctor.py"


@pytest.fixture
def doctor() -> ModuleType:
    spec = importlib.util.spec_from_file_location("k8s_doctor", SCRIPT)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module  # dataclasses need the module to be registered
    spec.loader.exec_module(module)
    return module


def pod(name: str, **status: object) -> dict:
    return {"metadata": {"namespace": "taskflow", "name": name}, "status": status}


FAKE = {
    "pods": {
        "items": [
            pod(
                "healthy",
                phase="Running",
                containerStatuses=[{"name": "api", "ready": True, "state": {"running": {}}}],
            ),
            pod(
                "crashy",
                phase="Running",
                containerStatuses=[
                    {
                        "name": "api",
                        "ready": False,
                        "state": {"waiting": {"reason": "CrashLoopBackOff", "message": "back-off"}},
                    }
                ],
            ),
            pod(
                "hungry",
                phase="Running",
                containerStatuses=[
                    {
                        "name": "api",
                        "ready": True,
                        "restartCount": 4,
                        "state": {"running": {}},
                        "lastState": {"terminated": {"reason": "OOMKilled"}},
                    }
                ],
            ),
            pod(
                "stuck",
                phase="Pending",
                conditions=[
                    {
                        "type": "PodScheduled",
                        "reason": "Unschedulable",
                        "message": "0/3 nodes: Insufficient cpu",
                    }
                ],
            ),
            pod("done-job", phase="Succeeded"),
        ]
    },
    "services": {
        "items": [
            {"metadata": {"namespace": "taskflow", "name": "taskflow"}, "spec": {"selector": {"app": "x"}}},
            {"metadata": {"namespace": "taskflow", "name": "postgres"}, "spec": {"selector": {"app": "pg"}}},
        ]
    },
    "endpointslices": {
        "items": [
            {
                "metadata": {"namespace": "taskflow", "labels": {"kubernetes.io/service-name": "postgres"}},
                "endpoints": [{"conditions": {"ready": True}}],
            },
        ]
    },
}


def test_finds_each_kind_of_problem(doctor: ModuleType, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(doctor, "kubectl_json", lambda args: FAKE[args[1]])
    findings = doctor.check_pods(["-n", "taskflow"]) + doctor.check_services(["-n", "taskflow"])
    problems = {(f.obj, f.problem) for f in findings}
    assert problems == {
        ("crashy", "CrashLoopBackOff"),
        ("hungry", "OOMKilled"),
        ("stuck", "Unschedulable"),
        ("svc/taskflow", "NoEndpoints"),
    }


def test_healthy_cluster_exits_zero(
    doctor: ModuleType, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    empty = {"pods": {"items": []}, "services": {"items": []}, "endpointslices": {"items": []}}
    monkeypatch.setattr(doctor, "kubectl_json", lambda args: empty[args[1]])
    monkeypatch.setattr(doctor.shutil, "which", lambda _: "/usr/bin/kubectl")
    monkeypatch.setattr("sys.argv", ["k8s_doctor.py"])
    assert doctor.main() == 0
    assert "Healthy" in capsys.readouterr().out
