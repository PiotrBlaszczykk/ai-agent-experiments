from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path


FRONTEND_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FRONTEND_ROOT))

from aggregate_runs import aggregate_all  # noqa: E402


class AggregateRunsTest(unittest.TestCase):
    def test_merges_reasoning_text_and_tools_chronologically(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            run = root / "experiments" / "example" / "results" / "run01"
            run.mkdir(parents=True)
            (run / "provider-reasoning.jsonl").write_text(
                json.dumps(
                    {
                        "request_number": 1,
                        "started_at_utc": "2026-08-23T10:00:00Z",
                        "reasoning": "Inspect first.",
                    }
                )
                + "\n",
                encoding="utf-8",
            )
            trace = [
                {
                    "type": "tool_use",
                    "timestamp": 1787479202000,
                    "part": {
                        "tool": "read",
                        "state": {
                            "status": "completed",
                            "input": {"filePath": "/workspace/app.py"},
                            "output": "print('ok')",
                            "metadata": {},
                            "time": {"start": 1787479201000, "end": 1787479202000},
                        },
                    },
                },
                {
                    "type": "text",
                    "timestamp": 1787479203000,
                    "part": {"text": "Done."},
                },
            ]
            (run / "trace.jsonl").write_text(
                "".join(json.dumps(item) + "\n" for item in trace), encoding="utf-8"
            )
            (run / "summary.json").write_text(
                json.dumps({"tool_calls": 1, "total_tokens": 10, "files_changed": []}),
                encoding="utf-8",
            )
            (run / "AGENTS.md").write_text("Base instructions.\nExperimental line.\n", encoding="utf-8")
            (run / "prompt.txt").write_text("Fix the bug.\n", encoding="utf-8")
            baseline_agents = root / "baseline-AGENTS.md"
            baseline_prompt = root / "baseline-prompt.txt"
            baseline_agents.write_text("Base instructions.\n", encoding="utf-8")
            baseline_prompt.write_text("Fix the bug.\n", encoding="utf-8")

            output = root / "output"
            manifest = aggregate_all(
                root / "experiments",
                output,
                baseline_agents,
                baseline_prompt,
            )
            run_output = output / "example" / "run01"
            result = json.loads((run_output / "run01.json").read_text(encoding="utf-8"))

            self.assertEqual(manifest["run_count"], 1)
            self.assertEqual(
                [event["type"] for event in result["timeline"]],
                ["model_thinks", "model_does", "model_says"],
            )
            self.assertEqual(result["timeline"][0]["model_thinks"], "Inspect first.")
            self.assertEqual(result["timeline"][1]["model_does"]["tool"], "read")
            self.assertEqual(result["timeline"][2]["model_says"], "Done.")
            self.assertIn("+Experimental line.", result["context"]["agents_md"]["diff"])
            self.assertTrue(result["context"]["prompt"]["matches_baseline"])
            self.assertEqual((run_output / "AGENTS.md").read_text(encoding="utf-8"), "Base instructions.\nExperimental line.\n")
            self.assertEqual((run_output / "prompt.txt").read_text(encoding="utf-8"), "Fix the bug.\n")


if __name__ == "__main__":
    unittest.main()
