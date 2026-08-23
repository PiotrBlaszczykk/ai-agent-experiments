from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path


APP_PATH = Path(__file__).resolve().parents[1] / "code" / "backend" / "app.py"


def load_app_module():
    spec = importlib.util.spec_from_file_location("dashboard_app", APP_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError("Could not load dashboard Flask app.")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class DashboardApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.module = load_app_module()
        cls.client = cls.module.app.test_client()

    def test_serves_built_frontend_and_manifest(self) -> None:
        frontend_response = self.client.get("/")
        self.assertEqual(frontend_response.status_code, 200)
        frontend_response.close()
        response = self.client.get("/api/experiments")
        self.assertEqual(response.status_code, 200)
        self.assertGreaterEqual(response.get_json()["experiment_count"], 1)

    def test_serves_chronological_run(self) -> None:
        response = self.client.get("/api/experiments/goblin-experiment/runs/run06")
        self.assertEqual(response.status_code, 200)
        result = response.get_json()
        self.assertEqual(result["run_id"], "run06")
        self.assertEqual(
            [event["type"] for event in result["timeline"][:3]],
            ["model_thinks", "model_does", "model_does"],
        )

    def test_rejects_unsafe_names(self) -> None:
        response = self.client.get("/api/experiments/../runs/run06")
        self.assertEqual(response.status_code, 400)


if __name__ == "__main__":
    unittest.main()
