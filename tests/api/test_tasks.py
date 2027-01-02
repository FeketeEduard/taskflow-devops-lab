"""API tests: drive the app through HTTP like a real client would.

Pattern used in every test - Arrange / Act / Assert:
  1. Arrange: create the data you need (fixtures do most of it)
  2. Act:     make ONE request
  3. Assert:  check status code AND body
"""

import pytest
from fastapi.testclient import TestClient


def test_create_and_get_task(client: TestClient, alice: dict[str, str]) -> None:
    created = client.post("/api/v1/tasks", json={"title": "Write Dockerfile", "priority": 1}, headers=alice)
    assert created.status_code == 201
    task = created.json()
    assert task["title"] == "Write Dockerfile"
    assert task["done"] is False

    fetched = client.get(f"/api/v1/tasks/{task['id']}", headers=alice)
    assert fetched.status_code == 200
    assert fetched.json() == task


def test_list_is_sorted_by_priority(client: TestClient, alice: dict[str, str]) -> None:
    for title, priority in [("low", 5), ("urgent", 1), ("normal", 3)]:
        client.post("/api/v1/tasks", json={"title": title, "priority": priority}, headers=alice)
    titles = [t["title"] for t in client.get("/api/v1/tasks", headers=alice).json()]
    assert titles == ["urgent", "normal", "low"]


def test_filter_by_done(client: TestClient, alice: dict[str, str]) -> None:
    first = client.post("/api/v1/tasks", json={"title": "a"}, headers=alice).json()
    client.post("/api/v1/tasks", json={"title": "b"}, headers=alice)
    client.patch(f"/api/v1/tasks/{first['id']}", json={"done": True}, headers=alice)

    done = client.get("/api/v1/tasks", params={"done": True}, headers=alice).json()
    assert [t["title"] for t in done] == ["a"]


def test_pagination(client: TestClient, alice: dict[str, str]) -> None:
    for i in range(5):
        client.post("/api/v1/tasks", json={"title": f"t{i}"}, headers=alice)
    page = client.get("/api/v1/tasks", params={"limit": 2, "offset": 2}, headers=alice).json()
    assert [t["title"] for t in page] == ["t2", "t3"]


def test_partial_update_keeps_other_fields(client: TestClient, alice: dict[str, str]) -> None:
    task = client.post(
        "/api/v1/tasks", json={"title": "keep me", "description": "details"}, headers=alice
    ).json()
    updated = client.patch(f"/api/v1/tasks/{task['id']}", json={"done": True}, headers=alice).json()
    assert updated["done"] is True
    assert updated["title"] == "keep me"
    assert updated["description"] == "details"


def test_delete_task(client: TestClient, alice: dict[str, str]) -> None:
    task = client.post("/api/v1/tasks", json={"title": "temp"}, headers=alice).json()
    assert client.delete(f"/api/v1/tasks/{task['id']}", headers=alice).status_code == 204
    assert client.get(f"/api/v1/tasks/{task['id']}", headers=alice).status_code == 404


def test_missing_task_returns_404(client: TestClient, alice: dict[str, str]) -> None:
    assert client.get("/api/v1/tasks/999999", headers=alice).status_code == 404


# parametrize = run the same test with many inputs. Great for validation rules.
@pytest.mark.parametrize(
    "payload",
    [
        {},  # title missing
        {"title": ""},  # empty title
        {"title": "x" * 201},  # too long
        {"title": "ok", "priority": 0},  # priority below range
        {"title": "ok", "priority": 6},  # priority above range
        {"title": "ok", "priority": "high"},  # wrong type
    ],
)
def test_invalid_task_payloads_are_rejected(
    client: TestClient, alice: dict[str, str], payload: dict[str, object]
) -> None:
    assert client.post("/api/v1/tasks", json=payload, headers=alice).status_code == 422


@pytest.mark.parametrize("params", [{"limit": 0}, {"limit": 101}, {"offset": -1}])
def test_invalid_pagination_is_rejected(
    client: TestClient, alice: dict[str, str], params: dict[str, int]
) -> None:
    assert client.get("/api/v1/tasks", params=params, headers=alice).status_code == 422


def test_register_and_me(client: TestClient) -> None:
    created = client.post("/api/v1/users", json={"username": "carol"})
    assert created.status_code == 201
    token = created.json()["api_token"]
    me = client.get("/api/v1/users/me", headers={"Authorization": f"Bearer {token}"})
    assert me.json()["username"] == "carol"
    assert "api_token" not in me.json()


def test_duplicate_username_conflicts(client: TestClient) -> None:
    client.post("/api/v1/users", json={"username": "dave"})
    assert client.post("/api/v1/users", json={"username": "dave"}).status_code == 409


@pytest.mark.parametrize("username", ["ab", "UPPER", "has space", "x" * 33, "semi;colon"])
def test_invalid_usernames_are_rejected(client: TestClient, username: str) -> None:
    assert client.post("/api/v1/users", json={"username": username}).status_code == 422


@pytest.mark.parametrize(
    "title",
    [
        "   ",  # spaces
        "\t\n",  # tabs and newlines
        "\u00a0",  # non-breaking space: looks empty, but it is not ""
    ],
)
def test_whitespace_title_is_rejected(client: TestClient, alice: dict[str, str], title: str) -> None:
    response = client.post("/api/v1/tasks", json={"title": title}, headers=alice)
    assert response.status_code == 422
    assert response.json()["detail"][0]["loc"] == ["body", "title"]


@pytest.mark.parametrize("title", ["user name", "  Learn Kubernetes  "])
def test_title_with_real_text_is_accepted(client: TestClient, alice: dict[str, str], title: str) -> None:
    response = client.post("/api/v1/tasks", json={"title": title}, headers=alice)
    assert response.status_code == 201
    assert response.json()["title"] == title.strip()


def test_stats_count_all_and_done_tasks(client: TestClient, alice: dict[str, str]) -> None:
    # Arrange: Alice creates 3 tasks and finishes the first one
    ids = []
    for title in ["one", "two", "three"]:
        created = client.post("/api/v1/tasks", json={"title": title}, headers=alice)
        ids.append(created.json()["id"])
    client.patch(f"/api/v1/tasks/{ids[0]}", json={"done": True}, headers=alice)

    # Act: ask for her stats
    response = client.get("/api/v1/tasks/stats", headers=alice)

    # Assert: the exact answer
    assert response.status_code == 200
    assert response.json() == {"total": 3, "done": 1}


def test_stats_for_a_new_user_are_zero(client: TestClient, alice: dict[str, str]) -> None:
    response = client.get("/api/v1/tasks/stats", headers=alice)

    assert response.status_code == 200
    assert response.json() == {"total": 0, "done": 0}

