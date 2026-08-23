from __future__ import annotations

import json
import os
import re
from pathlib import Path
from typing import Any

from flask import Flask, jsonify, send_from_directory


FRONTEND_ROOT = Path(__file__).resolve().parents[2]
AGGREGATED_ROOT = FRONTEND_ROOT / "agregated-runs"
DIST_ROOT = Path(__file__).resolve().parents[1] / "frontend" / "dist"
SAFE_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")

app = Flask(__name__, static_folder=None)


def read_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"Expected a JSON object in {path.name}")
    return value


@app.after_request
def disable_api_cache(response):
    if response.content_type == "application/json":
        response.headers["Cache-Control"] = "no-store"
    return response


@app.get("/api/health")
def health():
    return jsonify(
        {
            "status": "ok",
            "pid": os.getpid(),
            "aggregates_available": (AGGREGATED_ROOT / "index.json").is_file(),
        }
    )


@app.get("/api/experiments")
def experiments():
    index_path = AGGREGATED_ROOT / "index.json"
    if not index_path.is_file():
        return (
            jsonify(
                {
                    "error": "Aggregated runs are missing.",
                    "hint": "Run frontend/aggregate_runs.py first.",
                }
            ),
            404,
        )
    return jsonify(read_json(index_path))


@app.get("/api/experiments/<experiment>/runs/<run_id>")
def run_details(experiment: str, run_id: str):
    if not SAFE_NAME.fullmatch(experiment) or not SAFE_NAME.fullmatch(run_id):
        return jsonify({"error": "Invalid experiment or run name."}), 400
    path = AGGREGATED_ROOT / experiment / run_id / f"{run_id}.json"
    if not path.is_file():
        return jsonify({"error": "Run not found."}), 404
    return jsonify(read_json(path))


@app.get("/")
def index():
    if not (DIST_ROOT / "index.html").is_file():
        return (
            "React build not found. Run `npm --prefix frontend/code/frontend run build`.",
            503,
        )
    return send_from_directory(DIST_ROOT, "index.html")


@app.get("/<path:path>")
def frontend_assets(path: str):
    candidate = DIST_ROOT / path
    if candidate.is_file():
        return send_from_directory(DIST_ROOT, path)
    if (DIST_ROOT / "index.html").is_file():
        return send_from_directory(DIST_ROOT, "index.html")
    return "React build not found.", 503


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000, debug=False)
