# Baseline runs

Repeated canonical baseline condition for comparison with experiments under
`experiments/`. Inputs are read directly from `basline-task`; they are not
customized in this directory.

## Validate

```powershell
& ".\Invoke-Experiment.ps1" -Runs 10 -ValidateOnly
```

## Run

```powershell
& ".\Invoke-Experiment.ps1" -Runs 10
```

The runner chooses the next free `runXX` identifiers and never overwrites an
existing run. Results and aggregate reports are stored in `results/`.

Run the wrapper without allocating a pseudo-terminal. With nested PowerShell,
Docker Desktop, and OpenCode 1.18.18, PTY mode can stall OpenCode at `init`.
