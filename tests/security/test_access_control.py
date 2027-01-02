"""Security tests for authorization.

These are the tests that turn a vulnerability into a red pipeline. Each test
plays the attacker: Bob holds a valid account and tries to reach Alice's data.
If someone ever removes an owner check, one of these goes red.
"""

import pytest
from fastapi.testclient import TestClient


def test_user_cannot_read_another_users_task(
    client: TestClient, bob: dict[str, str], alice_task: dict[str, object]
) -> None:
    response = client.get(f"/api/v1/tasks/{alice_task['id']}", headers=bob)
    # 404 and not 403: we do not even confirm that the task exists.
    assert response.status_code == 404


def test_user_cannot_update_another_users_task(
    client: TestClient, alice: dict[str, str], bob: dict[str, str], alice_task: dict[str, object]
) -> None:
    response = client.patch(f"/api/v1/tasks/{alice_task['id']}", json={"title": "pwned"}, headers=bob)
    assert response.status_code == 404
    # ...and the task really is unchanged
    still = client.get(f"/api/v1/tasks/{alice_task['id']}", headers=alice).json()
    assert still["title"] == "Alice's secret plan"


def test_user_cannot_delete_another_users_task(
    client: TestClient, alice: dict[str, str], bob: dict[str, str], alice_task: dict[str, object]
) -> None:
    assert client.delete(f"/api/v1/tasks/{alice_task['id']}", headers=bob).status_code == 404
    assert client.get(f"/api/v1/tasks/{alice_task['id']}", headers=alice).status_code == 200


def test_listing_only_shows_own_tasks(
    client: TestClient, alice: dict[str, str], bob: dict[str, str], alice_task: dict[str, object]
) -> None:
    client.post("/api/v1/tasks", json={"title": "Bob's task"}, headers=bob)
    bob_titles = [t["title"] for t in client.get("/api/v1/tasks", headers=bob).json()]
    assert bob_titles == ["Bob's task"]


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/api/v1/tasks/stats"),
        ("GET", "/api/v1/tasks"),
        ("POST", "/api/v1/tasks"),
        ("GET", "/api/v1/tasks/1"),
        ("PATCH", "/api/v1/tasks/1"),
        ("DELETE", "/api/v1/tasks/1"),
        ("GET", "/api/v1/users/me"),
        ("POST", "/api/v1/users/me/token/rotate"),
    ],
)
def test_every_protected_endpoint_requires_a_token(client: TestClient, method: str, path: str) -> None:
    response = client.request(method, path, json={"title": "x"})
    assert response.status_code == 401


def test_patch_cannot_change_the_owner(
    client: TestClient, alice: dict[str, str], bob: dict[str, str], alice_task: dict[str, object]
) -> None:
    bob_id = client.get("/api/v1/users/me", headers=bob).json()["id"]
    url = f"/api/v1/tasks/{alice_task['id']}"

    response = client.patch(url, json={"title": "renamed", "owner_id": bob_id}, headers=alice)

    assert response.status_code in (200, 422)  # ignored or refused are both safe; a crash is not
    assert client.get(url, headers=alice).status_code == 200  # Alice still owns it
    assert client.get(url, headers=bob).status_code == 404  # Bob did not receive it
    assert client.get("/api/v1/tasks", headers=bob).json() == []


def test_stats_only_count_my_own_tasks(
    client: TestClient, alice: dict[str, str], bob: dict[str, str], alice_task: dict[str, object]
) -> None:
    # Arrange: Alice has 1 task and finishes it; Bob creates 1 task of his own
    client.patch(f"/api/v1/tasks/{alice_task['id']}", json={"done": True}, headers=alice)
    client.post("/api/v1/tasks", json={"title": "Bob's task"}, headers=bob)

    # Act + Assert: each one sees only their own numbers
    assert client.get("/api/v1/tasks/stats", headers=bob).json() == {"total": 1, "done": 0}
    assert client.get("/api/v1/tasks/stats", headers=alice).json() == {"total": 1, "done": 1}
