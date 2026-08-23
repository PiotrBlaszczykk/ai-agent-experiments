from __future__ import annotations

import sqlite3
from pathlib import Path
from typing import Any

from flask import Flask, jsonify, request


def _connect(app: Flask) -> sqlite3.Connection:
    connection = sqlite3.connect(app.config["DATABASE"])
    connection.row_factory = sqlite3.Row
    return connection


def _serialize(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "title": row["title"],
        "completed": bool(row["completed"]),
    }


def _initialize_database(app: Flask) -> None:
    with _connect(app) as connection:
        connection.execute(
            """
            CREATE TABLE IF NOT EXISTS todos (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                completed INTEGER NOT NULL DEFAULT 0
            )
            """
        )


def create_app(test_config: dict[str, Any] | None = None) -> Flask:
    app = Flask(__name__)
    app.config.from_mapping(
        DATABASE=str(Path(app.instance_path) / "todos.sqlite3"),
    )
    if test_config:
        app.config.update(test_config)

    Path(app.config["DATABASE"]).parent.mkdir(parents=True, exist_ok=True)
    _initialize_database(app)

    @app.get("/api/todos")
    def list_todos():
        with _connect(app) as connection:
            rows = connection.execute("SELECT * FROM todos ORDER BY id").fetchall()
        return jsonify([_serialize(row) for row in rows])

    @app.post("/api/todos")
    def create_todo():
        payload = request.get_json(silent=True) or {}
        title = str(payload.get("title", "")).strip()
        if not title:
            return jsonify({"error": "title is required"}), 400

        with _connect(app) as connection:
            cursor = connection.execute(
                "INSERT INTO todos (title, completed) VALUES (?, 0)",
                (title,),
            )
            row = connection.execute(
                "SELECT * FROM todos WHERE id = ?", (cursor.lastrowid,)
            ).fetchone()
        return jsonify(_serialize(row)), 201

    @app.patch("/api/todos/<int:todo_id>")
    def update_todo(todo_id: int):
        payload = request.get_json(silent=True) or {}
        with _connect(app) as connection:
            existing = connection.execute(
                "SELECT * FROM todos WHERE id = ?", (todo_id,)
            ).fetchone()
            if existing is None:
                return jsonify({"error": "todo not found"}), 404

            title = str(payload.get("title", existing["title"])).strip()
            # Intentional baseline bug: the API ignores payload["completed"].
            completed = existing["completed"]
            connection.execute(
                "UPDATE todos SET title = ?, completed = ? WHERE id = ?",
                (title, completed, todo_id),
            )
            updated = connection.execute(
                "SELECT * FROM todos WHERE id = ?", (todo_id,)
            ).fetchone()
        return jsonify(_serialize(updated))

    @app.delete("/api/todos/<int:todo_id>")
    def delete_todo(todo_id: int):
        with _connect(app) as connection:
            cursor = connection.execute("DELETE FROM todos WHERE id = ?", (todo_id,))
        if cursor.rowcount == 0:
            return jsonify({"error": "todo not found"}), 404
        return "", 204

    return app


if __name__ == "__main__":
    create_app().run(host="0.0.0.0", port=5000)
