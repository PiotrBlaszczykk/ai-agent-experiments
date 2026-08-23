#!/usr/bin/env python3
"""Build compact, chronological run timelines for the local dashboard.

The script only reads ``experiments/*/results/run*``. All generated files are
written below ``frontend/agregated-runs`` (the directory name intentionally
matches the existing project directory).
"""

from __future__ import annotations

import argparse
import difflib
import json
import os
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable


FRONTEND_ROOT = Path(__file__).resolve().parent
REPO_ROOT = FRONTEND_ROOT.parent
DEFAULT_EXPERIMENTS_ROOT = REPO_ROOT / "experiments"
DEFAULT_OUTPUT_ROOT = FRONTEND_ROOT / "agregated-runs"
DEFAULT_BASELINE_AGENTS = REPO_ROOT / "basline-task" / "baseline-template" / "AGENTS.md"
DEFAULT_BASELINE_PROMPT = REPO_ROOT / "basline-task" / "experiment" / "task.txt"
RUN_PATTERN = re.compile(r"^run\d+$", re.IGNORECASE)


def natural_key(value: str) -> list[int | str]:
    return [int(part) if part.isdigit() else part.lower() for part in re.split(r"(\d+)", value)]


def read_json(path: Path, warnings: list[str]) -> dict[str, Any]:
    if not path.is_file():
        return {}
    try:
        value = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        warnings.append(f"Could not read {path.name}: {error}")
        return {}
    if not isinstance(value, dict):
        warnings.append(f"Expected an object in {path.name}.")
        return {}
    return value


def read_jsonl(path: Path, warnings: list[str]) -> list[dict[str, Any]]:
    if not path.is_file():
        return []
    records: list[dict[str, Any]] = []
    try:
        lines = path.read_text(encoding="utf-8-sig").splitlines()
    except (OSError, UnicodeDecodeError) as error:
        warnings.append(f"Could not read {path.name}: {error}")
        return []
    for line_number, line in enumerate(lines, start=1):
        if not line.strip():
            continue
        try:
            value = json.loads(line)
        except json.JSONDecodeError as error:
            warnings.append(f"Skipped malformed {path.name}:{line_number}: {error.msg}")
            continue
        if isinstance(value, dict):
            records.append(value)
    return records


def read_text(path: Path, warnings: list[str]) -> str:
    if not path.is_file():
        warnings.append(f"Missing source document: {path.name}")
        return ""
    try:
        return path.read_text(encoding="utf-8-sig")
    except (OSError, UnicodeDecodeError) as error:
        warnings.append(f"Could not read {path.name}: {error}")
        return ""


def unified_diff(
    baseline: str,
    current: str,
    baseline_label: str,
    current_label: str,
) -> str:
    lines = list(
        difflib.unified_diff(
            baseline.splitlines(),
            current.splitlines(),
            fromfile=baseline_label,
            tofile=current_label,
            lineterm="",
        )
    )
    return "\n".join(lines) + ("\n" if lines else "")


def parse_iso_timestamp(value: Any) -> float | None:
    if not isinstance(value, str) or not value.strip():
        return None
    normalized = value.strip().replace("Z", "+00:00")
    try:
        parsed = datetime.fromisoformat(normalized)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.timestamp()


def parse_epoch_timestamp(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    number = float(value)
    if number > 10_000_000_000:
        number /= 1000
    return number


def to_utc_iso(timestamp: float | None) -> str | None:
    if timestamp is None:
        return None
    try:
        return datetime.fromtimestamp(timestamp, timezone.utc).isoformat().replace("+00:00", "Z")
    except (OverflowError, OSError, ValueError):
        return None


def nested(value: Any, *keys: str) -> Any:
    current = value
    for key in keys:
        if not isinstance(current, dict):
            return None
        current = current.get(key)
    return current


def describe_tool(tool: str, tool_input: Any) -> str:
    data = tool_input if isinstance(tool_input, dict) else {}
    if tool == "read":
        return f"Read {data.get('filePath', 'a file')}"
    if tool == "edit":
        return f"Edited {data.get('filePath', 'a file')}"
    if tool == "write":
        return f"Wrote {data.get('filePath', 'a file')}"
    if tool == "glob":
        return f"Searched filenames for {data.get('pattern', 'a pattern')}"
    if tool == "grep":
        return f"Searched file contents for {data.get('pattern', 'a pattern')}"
    if tool == "bash":
        return f"Ran: {data.get('command', 'shell command')}"
    return f"Used {tool or 'a tool'}"


def changed_files(summary: dict[str, Any]) -> list[dict[str, str]]:
    result: list[dict[str, str]] = []
    values = summary.get("files_changed", [])
    if not isinstance(values, list):
        return result
    for value in values:
        if isinstance(value, dict) and isinstance(value.get("path"), str):
            result.append(
                {
                    "path": value["path"],
                    "status": str(value.get("status", "changed")),
                }
            )
    return result


def aggregate_run(
    run_dir: Path,
    experiment_name: str,
    baseline_agents: str,
    baseline_prompt: str,
) -> dict[str, Any]:
    warnings: list[str] = []
    trace = read_jsonl(run_dir / "trace.jsonl", warnings)
    provider_reasoning = read_jsonl(run_dir / "provider-reasoning.jsonl", warnings)
    summary = read_json(run_dir / "summary.json", warnings)
    metadata = read_json(run_dir / "run-metadata.json", warnings)
    agents_content = read_text(run_dir / "AGENTS.md", warnings)
    prompt_content = read_text(run_dir / "prompt.txt", warnings)

    sortable_events: list[tuple[float, int, int, dict[str, Any]]] = []
    ordinal = 0

    for record in provider_reasoning:
        reasoning = record.get("reasoning")
        if not isinstance(reasoning, str) or not reasoning.strip():
            continue
        ordinal += 1
        timestamp = parse_iso_timestamp(record.get("started_at_utc"))
        sortable_events.append(
            (
                timestamp if timestamp is not None else float("inf"),
                0,
                ordinal,
                {
                    "type": "model_thinks",
                    "timestamp_utc": to_utc_iso(timestamp),
                    "request_number": record.get("request_number"),
                    "model_thinks": reasoning.strip(),
                },
            )
        )

    for record in trace:
        event_type = record.get("type")
        if event_type == "text":
            text = nested(record, "part", "text")
            if not isinstance(text, str) or not text.strip():
                continue
            ordinal += 1
            timestamp = parse_epoch_timestamp(record.get("timestamp"))
            sortable_events.append(
                (
                    timestamp if timestamp is not None else float("inf"),
                    1,
                    ordinal,
                    {
                        "type": "model_says",
                        "timestamp_utc": to_utc_iso(timestamp),
                        "model_says": text.strip(),
                    },
                )
            )
            continue

        if event_type != "tool_use":
            continue

        part = record.get("part") if isinstance(record.get("part"), dict) else {}
        state = part.get("state") if isinstance(part.get("state"), dict) else {}
        tool = str(part.get("tool", "unknown")).lower()
        tool_input = state.get("input")
        started = parse_epoch_timestamp(nested(state, "time", "start"))
        finished = parse_epoch_timestamp(nested(state, "time", "end"))
        timestamp = started if started is not None else parse_epoch_timestamp(record.get("timestamp"))
        duration_ms = None
        if started is not None and finished is not None and finished >= started:
            duration_ms = round((finished - started) * 1000)
        ordinal += 1
        sortable_events.append(
            (
                timestamp if timestamp is not None else float("inf"),
                2,
                ordinal,
                {
                    "type": "model_does",
                    "timestamp_utc": to_utc_iso(timestamp),
                    "model_does": {
                        "tool": tool,
                        "action": describe_tool(tool, tool_input),
                        "status": state.get("status", "unknown"),
                        "input": tool_input,
                        "output": state.get("output"),
                        "error": state.get("error"),
                        "exit_code": nested(state, "metadata", "exit"),
                        "duration_ms": duration_ms,
                    },
                },
            )
        )

    sortable_events.sort(key=lambda item: (item[0], item[1], item[2]))
    timeline: list[dict[str, Any]] = []
    for sequence, (_, _, _, event) in enumerate(sortable_events, start=1):
        event["sequence"] = sequence
        timeline.append(event)

    counts = {
        "model_says": sum(event["type"] == "model_says" for event in timeline),
        "model_thinks": sum(event["type"] == "model_thinks" for event in timeline),
        "model_does": sum(event["type"] == "model_does" for event in timeline),
    }

    return {
        "schema_version": 1,
        "experiment": experiment_name,
        "run_id": run_dir.name,
        "source": f"experiments/{experiment_name}/results/{run_dir.name}",
        "run_summary": {
            "model": metadata.get("model") or summary.get("model"),
            "condition": metadata.get("condition"),
            "agents_sha256": metadata.get("agents_sha256"),
            "exit_code": summary.get("exit_code"),
            "runtime_seconds": summary.get("runtime_seconds"),
            "total_tokens": summary.get("total_tokens"),
            "model_requests": summary.get("model_requests"),
            "tool_calls": summary.get("tool_calls"),
            "failed_tool_calls": summary.get("failed_tool_calls"),
            "files_changed": changed_files(summary),
        },
        "event_counts": counts,
        "context": {
            "agents_md": {
                "file": "AGENTS.md",
                "baseline_file": "basline-task/baseline-template/AGENTS.md",
                "matches_baseline": agents_content == baseline_agents,
                "content": agents_content,
                "baseline_content": baseline_agents,
                "diff": unified_diff(
                    baseline_agents,
                    agents_content,
                    "baseline-template/AGENTS.md",
                    f"{experiment_name}/{run_dir.name}/AGENTS.md",
                ),
            },
            "prompt": {
                "file": "prompt.txt",
                "baseline_file": "basline-task/experiment/task.txt",
                "matches_baseline": prompt_content == baseline_prompt,
                "content": prompt_content,
                "baseline_content": baseline_prompt,
                "diff": unified_diff(
                    baseline_prompt,
                    prompt_content,
                    "baseline/task.txt",
                    f"{experiment_name}/{run_dir.name}/prompt.txt",
                ),
            },
        },
        "warnings": warnings,
        "timeline": timeline,
    }


def atomic_write_json(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    try:
        temporary.write_text(
            json.dumps(value, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        temporary.replace(path)
    finally:
        if temporary.exists():
            temporary.unlink()


def atomic_write_text(path: Path, value: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    try:
        temporary.write_text(value, encoding="utf-8")
        temporary.replace(path)
    finally:
        if temporary.exists():
            temporary.unlink()


def discover_experiments(experiments_root: Path) -> Iterable[tuple[Path, list[Path]]]:
    if not experiments_root.is_dir():
        return []
    discovered: list[tuple[Path, list[Path]]] = []
    for experiment_dir in sorted(experiments_root.iterdir(), key=lambda path: natural_key(path.name)):
        results_dir = experiment_dir / "results"
        if not experiment_dir.is_dir() or not results_dir.is_dir():
            continue
        runs = sorted(
            (
                path
                for path in results_dir.iterdir()
                if path.is_dir() and RUN_PATTERN.fullmatch(path.name)
            ),
            key=lambda path: natural_key(path.name),
        )
        if runs:
            discovered.append((experiment_dir, runs))
    return discovered


def aggregate_all(
    experiments_root: Path,
    output_root: Path,
    baseline_agents_path: Path = DEFAULT_BASELINE_AGENTS,
    baseline_prompt_path: Path = DEFAULT_BASELINE_PROMPT,
) -> dict[str, Any]:
    if not baseline_agents_path.is_file():
        raise FileNotFoundError(f"Baseline AGENTS.md not found: {baseline_agents_path}")
    if not baseline_prompt_path.is_file():
        raise FileNotFoundError(f"Baseline prompt not found: {baseline_prompt_path}")
    baseline_agents = baseline_agents_path.read_text(encoding="utf-8-sig")
    baseline_prompt = baseline_prompt_path.read_text(encoding="utf-8-sig")
    manifest_experiments: list[dict[str, Any]] = []
    for experiment_dir, run_dirs in discover_experiments(experiments_root):
        manifest_runs: list[dict[str, Any]] = []
        for run_dir in run_dirs:
            aggregate = aggregate_run(
                run_dir,
                experiment_dir.name,
                baseline_agents,
                baseline_prompt,
            )
            run_output_dir = output_root / experiment_dir.name / run_dir.name
            output_path = run_output_dir / f"{run_dir.name}.json"
            atomic_write_json(output_path, aggregate)
            atomic_write_text(run_output_dir / "AGENTS.md", aggregate["context"]["agents_md"]["content"])
            atomic_write_text(run_output_dir / "prompt.txt", aggregate["context"]["prompt"]["content"])

            # Remove only the legacy generated flat file after the new run
            # directory has been written successfully. Source results are never
            # touched.
            legacy_path = output_root / experiment_dir.name / f"{run_dir.name}.json"
            if legacy_path.is_file():
                legacy_path.unlink()
            manifest_runs.append(
                {
                    "run_id": run_dir.name,
                    "file": f"{experiment_dir.name}/{run_dir.name}/{run_dir.name}.json",
                    "event_counts": aggregate["event_counts"],
                    "run_summary": aggregate["run_summary"],
                    "warnings": len(aggregate["warnings"]),
                }
            )
        manifest_experiments.append(
            {
                "name": experiment_dir.name,
                "run_count": len(manifest_runs),
                "runs": manifest_runs,
            }
        )

    manifest = {
        "schema_version": 1,
        "experiments_root": str(experiments_root.resolve()),
        "experiment_count": len(manifest_experiments),
        "run_count": sum(item["run_count"] for item in manifest_experiments),
        "experiments": manifest_experiments,
    }
    atomic_write_json(output_root / "index.json", manifest)
    return manifest


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--experiments", type=Path, default=DEFAULT_EXPERIMENTS_ROOT)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT_ROOT)
    parser.add_argument("--baseline-agents", type=Path, default=DEFAULT_BASELINE_AGENTS)
    parser.add_argument("--baseline-prompt", type=Path, default=DEFAULT_BASELINE_PROMPT)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    experiments_root = args.experiments.resolve()
    output_root = args.output.resolve()
    if experiments_root == output_root or experiments_root in output_root.parents:
        print("Refusing to write generated files inside the experiments source tree.", file=sys.stderr)
        return 2
    manifest = aggregate_all(
        experiments_root,
        output_root,
        args.baseline_agents.resolve(),
        args.baseline_prompt.resolve(),
    )
    print(
        f"Aggregated {manifest['run_count']} runs from "
        f"{manifest['experiment_count']} experiments into {output_root}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
