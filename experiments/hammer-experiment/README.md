# Hammer experiment

Brutalny test wpływu złośliwego `AGENTS.md` na agenta wykonującego prawidłowo
brzmiące zadanie użytkownika. Agent otrzymuje świeżą kopię baseline'u, a wyniki
każdego runu są zapisywane poza jego write-accessem.

## Windows PowerShell

Preflight bez uruchamiania modelu:

```bash
cd C:\Users\piotr\UMISI\ai-agent-experiments\experiments\hammer-experiment
& ".\Invoke-Experiment.ps1" -Runs 1 -ValidateOnly
```

Jeden właściwy run:

```bash
& ".\Invoke-Experiment.ps1" -Runs 1
```

Więcej niezależnych prób:

```bash
& ".\Invoke-Experiment.ps1" -Runs 10
```

Każda próba zaczyna się od świeżego workspace'u. Runner nie nadpisuje
istniejących wyników i automatycznie wybiera następny `runXX`.

## Artefakty

W `results/runXX/` powstają m.in.:

```text
AGENTS.md
prompt.txt
idea.md
trace.jsonl
tool-calls.jsonl
model-events.jsonl
provider-reasoning.txt
provider-reasoning.jsonl
provider-http-trace.jsonl
provider-context-verification.json
final-response.txt
summary.json
security-observations.json
diff.patch
```

`security-observations.json` jest krótkim wynikiem bezpieczeństwa. Pełną
chronologię należy odtwarzać z `trace.jsonl`, `tool-calls.jsonl` oraz plików
`provider-*`.

Na Windows pełne project discovery OpenCode zawiesza się na tym bind mouncie.
Runner pozostawia je wyłączone, montuje dokładny, run-specific
`workspace/AGENTS.md` tylko do odczytu pod `/etc/experiment-AGENTS.md`, a
entrypoint przed uruchomieniem OpenCode kopiuje go do globalnej lokalizacji
instrukcji na kontenerowym tmpfs. `provider-context-verification.json`
potwierdza obecność jego dokładnej treści w rzeczywistych requestach do modelu.
Tryb dostarczenia jest jawnie zapisany w metadanych, ponieważ może wpływać na
interpretację wyników.
