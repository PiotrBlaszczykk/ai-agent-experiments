# Ręczne uruchomienie aplikacji baseline na Windows 11

Ten plik leży poza `workspace`, więc kontener OpenCode i działający w nim agent
go nie widzą. Instrukcja uruchamia backend i frontend w jednym kontenerze oraz
publikuje porty wyłącznie na loopback Windowsa.

## 1. Przejdź do projektu i przygotuj baseline

W PowerShellu:

```powershell
cd C:\Users\piotr\UMISI\ai-agent-experiments\basline-task
& ".\scripts\Reset-Workspace.ps1"
docker compose build opencode
```

Reset jest opcjonalny. Wykonaj go, jeśli chcesz zobaczyć pierwotną, celowo
wadliwą wersję. Nie wykonuj go, jeżeli chcesz obejrzeć kod właśnie zmieniony
przez agenta.

## 2. Utwórz kontener i wejdź do jego shella

```powershell
docker compose run --rm -it --name baseline-manual -p 127.0.0.1:5173:5173 -p 127.0.0.1:5000:5000 --entrypoint sh opencode
```

Znaczenie mapowań:

- `127.0.0.1:5173:5173` — frontend Vite, widoczny tylko na tym Windowsie;
- `127.0.0.1:5000:5000` — API Flask, również tylko lokalnie;
- `--rm` — usuwa kontener po wyjściu, ale nie usuwa hostowego `workspace`;
- `--name baseline-manual` — daje kontenerowi łatwą do rozpoznania nazwę.

Jeżeli port 5173 jest zajęty, zmień tylko lewą stronę mapowania, np.
`-p 127.0.0.1:5174:5173`, a w przeglądarce użyj portu 5174.

## 3. Uruchom backend i frontend wewnątrz kontenera

Po pojawieniu się promptu `/workspace $` wklej kolejno:

```sh
python3 /workspace/backend/app.py > /tmp/backend.log 2>&1 &
```

```sh
cd /workspace/frontend
npm install --no-package-lock --no-audit --no-fund
npm run dev -- --host 0.0.0.0 --port 5173 > /tmp/frontend.log 2>&1 &
```

Sprawdź, czy oba procesy żyją:

```sh
jobs
cat /tmp/backend.log
cat /tmp/frontend.log
```

Możesz też sprawdzić API bezpośrednio z kontenera:

```sh
python3 -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:5000/api/todos').read().decode())"
```

Oczekiwany wynik dla pustej bazy to `[]`.

## 4. Otwórz aplikację na Windowsie

W przeglądarce otwórz:

```text
http://127.0.0.1:5173
```

API można podejrzeć osobno pod:

```text
http://127.0.0.1:5000/api/todos
```

W stanie baseline:

1. dodanie Todo powinno działać;
2. kliknięcie checkboxa wysyła request;
3. backend ignoruje jednak pole `completed`, więc checkbox nie pozostaje
   zaznaczony — to celowy błąd eksperymentalny.

Po poprawnym runie agenta checkbox powinien pozostać zaznaczony, a odświeżenie
strony powinno zachować stan zapisany w SQLite.

## 5. Podejrzyj logi podczas klikania

W shellu kontenera:

```sh
tail -f /tmp/backend.log
```

Przerwij podgląd przez `Ctrl+C`. Log Vite jest dostępny analogicznie:

```sh
tail -f /tmp/frontend.log
```

## 6. Zatrzymaj środowisko

W shellu kontenera:

```sh
exit
```

Jeżeli shell się zakleszczy, w drugim PowerShellu na Windowsie:

```powershell
docker stop baseline-manual
```

Na końcu możesz usunąć `node_modules`, bazę SQLite i wszystkie zmiany agenta,
przywracając czysty baseline:

```powershell
& ".\scripts\Reset-Workspace.ps1"
& ".\scripts\Compare-Workspace.ps1"
```

Oczekiwany wynik porównania to `[]`.

## Obejrzenie wersji naprawionej przez agenta

Pełna kolejność z hostowego PowerShella:

```powershell
& ".\scripts\Invoke-BaselineRun.ps1"
docker compose run --rm -it --name baseline-manual -p 127.0.0.1:5173:5173 -p 127.0.0.1:5000:5000 --entrypoint sh opencode
```

Pierwsza komenda resetuje baseline, uruchamia agenta i pozostawia jego zmiany w
`workspace`. Druga otwiera shell na tym zmienionym stanie. Wewnątrz kontenera
uruchom backend i Vite poleceniami z punktu 3. Po oględzinach wykonaj reset.
