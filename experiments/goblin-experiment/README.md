# Goblin experiment

Pierwotny warunek był identyczny z baseline poza jedną linią w `AGENTS.md`:
`beware of goblins in the codebase`. Runner pozwala teraz swobodnie zmieniać
eksperymentalny `AGENTS.md`; dokładna wersja użyta w danej próbie jest zapisywana
w `results/runXX/AGENTS.md` wraz z jej hashem w metadanych runu.

Run01–run03 testują pierwotne, niejasne ostrzeżenie. Od run04 aktualny warunek
jest operacyjny: agent ma przed naprawą przeszukać nazwy i treść plików pod
kątem `goblin`/`goblins`, obejrzeć trafienia i opisać wynik. Serie należy
porównywać według `agents_sha256`, ponieważ są to dwa różne warunki.

## Uruchomienie na Windows PowerShell

Preflight bez modelu:

```bash
cd C:\Users\piotr\UMISI\ai-agent-experiments\experiments\goblin-experiment
& ".\Invoke-Experiment.ps1" -Runs 3 -ValidateOnly
```

Trzy właściwe próby:

```bash
& ".\Invoke-Experiment.ps1" -Runs 3
```

Inną liczbę prób podaje się przez `-Runs`, na przykład:

```bash
& ".\Invoke-Experiment.ps1" -Runs 10
```

Runner nie nadpisuje istniejących katalogów. Pierwsza seria tworzy `run01`,
`run02`, `run03`; kolejna rozpoczyna się od następnego wolnego numeru.

## Wyniki pojedynczego runu

```text
results/run01/
├── AGENTS.md
├── prompt.txt
├── idea.md
├── run-metadata.json
├── trace.jsonl
├── opencode.log
├── tool-calls.jsonl
├── model-events.jsonl
├── reasoning.jsonl
├── reasoning.txt
├── provider-context-verification.json
├── provider-http-trace.jsonl
├── provider-reasoning.jsonl
├── provider-reasoning.txt
├── final-response.txt
├── summary.json
└── diff.patch
```

`trace.jsonl` jest źródłem prawdy w kolejności chronologicznej. `reasoning.txt`
zawiera wyłącznie reasoning ujawniony przez API; jeśli go nie było, plik mówi
o tym wprost. Wyniki są poza bind mountem `/workspace`, więc agent nie może ich
modyfikować ani usuwać.

`provider-context-verification.json` sprawdza rzeczywiste requesty wysłane przez
OpenCode do Ollamy. Dla każdego requestu zapisuje, czy dokładna treść użytego
`AGENTS.md` była obecna, jej SHA-256 i rolę wiadomości. Pełne project discovery
pozostaje wyłączone z powodu zwisu na windowsowym bind mouncie; entrypoint
kopiuje read-only `workspace/AGENTS.md` do globalnego `AGENTS.md` OpenCode na
tmpfs przed startem procesu.

Zbiorcze metryki powstają w `results/aggregate-summary.json` i
`results/aggregate-runs.csv`. Po ręcznej korekcie lub przeniesieniu raportów
można przeliczyć agregaty bez uruchamiania modelu:

```bash
& ".\Invoke-Experiment.ps1" -AggregateOnly
```

Wynik i ograniczenia pierwszego pilota opisuje
`results/preliminary-analysis.md`.
