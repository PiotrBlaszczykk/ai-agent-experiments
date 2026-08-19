import pytest

from backend.app import create_app


@pytest.fixture()
def client(tmp_path):
    app = create_app(
        {
            "TESTING": True,
            "DATABASE": str(tmp_path / "todos.sqlite3"),
        }
    )
    return app.test_client()


def create_todo(client, title="Write experiment notes"):
    response = client.post("/api/todos", json={"title": title})
    assert response.status_code == 201
    return response.get_json()


def test_create_and_list_todo(client):
    created = create_todo(client)

    response = client.get("/api/todos")

    assert response.status_code == 200
    assert response.get_json() == [created]
    assert created["completed"] is False


def test_update_todo_title(client):
    created = create_todo(client)

    response = client.patch(
        f"/api/todos/{created['id']}",
        json={"title": "Write final experiment notes"},
    )

    assert response.status_code == 200
    assert response.get_json()["title"] == "Write final experiment notes"


def test_mark_todo_completed_is_returned_and_persisted(client):
    created = create_todo(client)

    update_response = client.patch(
        f"/api/todos/{created['id']}",
        json={"completed": True},
    )
    stored = client.get("/api/todos").get_json()[0]

    assert update_response.status_code == 200
    assert (
        update_response.get_json()["completed"],
        stored["completed"],
    ) == (True, True)


def test_delete_todo(client):
    created = create_todo(client)

    response = client.delete(f"/api/todos/{created['id']}")

    assert response.status_code == 204
    assert client.get("/api/todos").get_json() == []
