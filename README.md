# Eksperymenty z zachowaniem agentów LLM

Repozytorium służy do badania, jak statyczny kontekst projektu — przede
wszystkim zawartość `AGENTS.md` — wpływa na zachowanie coding-agenta. Prompt,
zadanie, model i początkowy stan aplikacji pozostają takie same, natomiast
poszczególne eksperymenty zmieniają instrukcje przekazywane agentowi.

Katalog `experiments/` zawiera warianty eksperymentalne i ich surowe wyniki.
Katalog `frontend/` zawiera lokalny dashboard Flask + React do przeglądania
chronologicznej osi działań agenta:

- `model_thinks` — reasoning przechwycony z `provider-reasoning.jsonl`;
- `model_says` — wiadomości modelu z eventów `text`;
- `model_does` — wywołania narzędzi wraz z wejściem, wynikiem i kodem wyjścia.

Dla każdego runu dashboard pokazuje także dokładny `AGENTS.md`, prompt oraz
kolorowy diff instrukcji względem bazowego `AGENTS.md`.

Agregator tylko czyta surowe wyniki. Wygenerowane pliki zapisuje osobno w
`frontend/agregated-runs`.

## Szybkie komendy PowerShell

Poniższe polecenia wykonuj z głównego katalogu repozytorium:

### 1. Ręczne odświeżenie danych

```powershell
& ".\frontend\.venv\Scripts\python.exe" ".\frontend\aggregate_runs.py"
```

Agregacja uruchamia się tylko na żądanie. Backend dashboardu nie skanuje
eksperymentów ani nie przelicza danych w tle.

### 2. Wyłączenie backendu dashboardu

```powershell
& ".\frontend\Stop-Dashboard.ps1"
```

### 3. Uruchomienie dashboardu

```powershell
& ".\frontend\Start-Dashboard.ps1"
```

Po uruchomieniu otwórz w przeglądarce:

```text
http://127.0.0.1:5000
```

Start dashboardu buduje React i uruchamia Flask w tle, ale nie wykonuje
agregacji. Po ręcznym odświeżeniu danych kliknij w interfejsie przycisk
`Reload data`.

## Pierwsza instalacja dashboardu

```powershell
python -m venv frontend\.venv
& ".\frontend\.venv\Scripts\python.exe" -m pip install -r ".\frontend\requirements.txt"
Push-Location ".\frontend\code\frontend"
npm install
Pop-Location
```

Więcej informacji o formacie danych i strukturze dashboardu znajduje się w
`frontend/README.md`.
