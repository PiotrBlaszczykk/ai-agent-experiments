# Run Observer

Local Flask + React dashboard for browsing coding-agent experiment runs as a
single chronological stream:

- `model_thinks` comes from `provider-reasoning.jsonl`;
- `model_says` comes from OpenCode `text` events in `trace.jsonl`;
- `model_does` comes from `tool_use` events, including inputs, outputs, errors,
  exit codes and durations.

Each run also contains the exact `AGENTS.md` and `prompt.txt` snapshots used by
the model. The dashboard can show either full file and a baseline comparison.
`AGENTS.md` is compared with `basline-task/baseline-template/AGENTS.md`; the
prompt is compared with `basline-task/experiment/task.txt`.

The aggregator reads `experiments/*/results/run*` and writes exclusively to
`frontend/agregated-runs`. It never writes to the source experiment results.

## Setup

From the repository root in PowerShell:

```powershell
python -m venv frontend\.venv
& ".\frontend\.venv\Scripts\python.exe" -m pip install -r frontend\requirements.txt
Push-Location frontend\code\frontend
npm install
Pop-Location
```

## Manual data refresh

```powershell
& ".\frontend\.venv\Scripts\python.exe" ".\frontend\aggregate_runs.py"
```

Aggregation runs only when this command is executed. The backend never scans
the experiment directories and does not regenerate data in the background.

## Start and stop the dashboard

```powershell
& ".\frontend\Start-Dashboard.ps1"
```

Then open `http://127.0.0.1:5000`. The backend runs in the background. Stop it
with:

```powershell
& ".\frontend\Stop-Dashboard.ps1"
```

Starting the dashboard builds React and launches Flask, but deliberately does
not run the aggregator. The **Reload data** button only reloads the existing
JSON files from `agregated-runs`.

To refresh data while the backend is running, execute the aggregation command
and then click **Reload data** in the browser.

To run the backend with a custom Python executable:

```powershell
& ".\frontend\Start-Dashboard.ps1" -PythonPath "C:\path\to\python.exe"
```

Generated layout:

```text
frontend/agregated-runs/
├── index.json
└── goblin-experiment/
    ├── run01/
    │   ├── run01.json
    │   ├── AGENTS.md
    │   └── prompt.txt
    ├── run02/
    │   └── ...
    └── ...
```
