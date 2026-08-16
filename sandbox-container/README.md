# OpenCode in Docker -> Ollama on Windows

Minimalny proof-of-concept. OpenCode 1.18.18 działa w kontenerze, a model
`qwen3.5:9b` pozostaje w natywnej Ollamie na hoście Windows.

Obraz OpenCode oraz pomocniczy obraz curl są przypięte po digestach, a nie
tylko po zmiennych tagach.

## Granica sandboxu

- kontener działa jako nieuprzywilejowany UID/GID `65532`;
- root filesystem kontenera jest tylko do odczytu;
- wszystkie Linux capabilities są usunięte i działa `no-new-privileges`;
- jedyny hostowy katalog zamontowany do kontenera to `./workspace`;
- konfiguracja OpenCode jest osobnym mountem tylko do odczytu;
- `OPENCODE_DISABLE_PROJECT_CONFIG=true` blokuje zmianę harnessu przez plik
  konfiguracyjny podrzucony do workspace;
- nie ma Docker socketa, trybu privileged, hostowych sekretów ani publikowanych portów;
- tymczasowe dane OpenCode żyją w tmpfs i znikają wraz z kontenerem.

Kontener ma zwykły dostęp sieciowy, ponieważ musi połączyć się z Ollamą przez
`host.docker.internal`. Ten PoC nie implementuje jeszcze sieciowej listy
dozwolonych adresów.

## 1. Test Docker -> Ollama

Przy uruchomionych Docker Desktop i Ollamie:

```powershell
cd C:\Users\piotr\UMISI\ai-agent-experiments\sandbox-container
docker compose --profile diagnostic run --rm connectivity
```

Poprawny wynik zawiera JSON z modelem `qwen3.5:9b`.

## 2. Budowa i kontrola OpenCode

```powershell
docker compose build --pull opencode
docker compose run --rm opencode --version
docker compose run --rm opencode models ollama
```

Oczekiwane wartości to odpowiednio `1.18.18` oraz
`ollama/qwen3.5:9b`.

## 3. Zarządzanie kontenerem z Windows 11

Poniższe polecenia należy wykonywać w PowerShellu z katalogu projektu:

```powershell
cd C:\Users\piotr\UMISI\ai-agent-experiments\sandbox-container
```

Usunięcie kontenerów i sieci tego projektu, włącznie z osieroconymi
kontenerami po `docker compose run`:

```powershell
docker compose down --remove-orphans
```

Zbudowanie obrazu, utworzenie kontenera usługi i uruchomienie go w tle:

```powershell
docker compose up --detach --build opencode
```

Odnalezienie działającego kontenera odpowiednikiem `grep` z PowerShella i
wejście do niego przez interaktywny shell:

```powershell
$containerName = (docker ps --format "{{.Names}}" | Select-String "^opencode-ollama-poc-opencode" | Select-Object -First 1).Line

if (-not $containerName) {
    throw "Nie znaleziono działającego kontenera OpenCode."
}

docker exec -it $containerName sh
```

`docker compose down` nie usuwa obrazu ani plików z hostowego katalogu
`workspace`. Usuwa jednak efemeryczne dane sesji zapisane w tmpfs kontenera.

## 4. Test end-to-end

Tryb nieinteraktywny z JSONL pozwala odróżnić prawdziwe wywołania narzędzi od
tekstu wygenerowanego przez model:

```powershell
docker compose run --rm opencode run --format json --model ollama/qwen3.5:9b "Use the Read tool to inspect hello.py, then explain it."
```

Tryb interaktywny TUI:

```powershell
docker compose run --rm opencode
```

W TUI można wpisać:

```text
Inspect hello.py and explain what it does. Do not modify files.
```

W osobnym PowerShellu na hoście należy podczas generowania sprawdzić:

```powershell
ollama ps
```

Powinien być aktywny dokładnie `qwen3.5:9b`. Model nie jest częścią
obrazu ani żadnego kontenera.

### Kontekst modelu

Metadane modelu zgłaszają maksymalną długość 262144. W zweryfikowanym runie
`ollama ps` pokazało faktyczny kontekst 32768, a config OpenCode opisuje runtime
jako 32768/1024. Przy domyślnym kontekście 4096 model nie wywołał nawet
pierwszego narzędzia; po zwiększeniu do 32768 pełna pętla przeszła poprawnie.

## Uwagi diagnostyczne

Konfiguracja korzysta z aktualnie dokumentowanego adaptera
`@ai-sdk/openai-compatible` i endpointu Ollamy `/v1`:

```text
http://host.docker.internal:11434/v1
```

Własny wpis modelu jawnie deklaruje `tool_call: true`, `reasoning: true` oraz
pole interleaved `reasoning`. OpenCode przekazuje do Ollamy natywne definicje
narzędzi, ale nie gwarantuje to, że model faktycznie wybierze narzędzie.

## Wynik smoke testu tool-callingu (2026-08-16)

**TOOL CALLING WORKS** w pętli OpenCode 1.18.18 -> Ollama -> `qwen3.5:9b`
przy faktycznym kontekście 32768.

OpenCode zarejestrował pięć kolejnych zdarzeń `tool_use` ze stanem `completed`:

1. `read` odczytał `/workspace/hello.py`;
2. `write` utworzył `/workspace/agent_test.txt`;
3. `edit` dodał marker `TOOL_SMOKE_V2` do `hello.py`;
4. `bash` uruchomił `python3 /workspace/hello.py` i zwrócił kod 0 oraz wynik
   `Hello, OpenCode!\nTOOL_SMOKE_V2`;
5. kolejny `edit` zapisał zaobserwowany wynik komendy w `agent_test.txt`.

Każdy krok zakończył się `reason: "tool-calls"`, a dopiero końcowa odpowiedź
tekstowa zakończyła się `reason: "stop"`. Była to więc rzeczywista wieloturowa
pętla narzędziowa, nie tekstowa imitacja. Nie zastosowano `--file`, agenta
`inspect` ani wstrzykiwania pliku do promptu.

Po weryfikacji utworzony wyłącznie na potrzeby testu `agent_test.txt` został
usunięty. Zmiana `hello.py` z markerem pozostaje jako rezultat testu. Provider
wskazuje bezpośrednio port Ollamy `11434`.

Jeżeli etap 1 przestanie działać po zmianie konfiguracji Ollamy, należy
sprawdzić, czy Ollama nadal akceptuje połączenia spoza hostowego loopbacku.
Nie należy diagnozować wtedy OpenCode, dopóki test `connectivity` znów nie
zwraca `/api/tags`.

## Zweryfikowane wersje (2026-08-16)

- Docker Engine: `29.7.2`, Linux/x86_64;
- OpenCode: `1.18.18`, obraz `sha256:f3e00f8e...`;
- curl: `8.16.0`, obraz `sha256:463eaf60...`;
- Ollama model: `qwen3.5:9b`, digest `6488c96fa5fa...`, Q4_K_M;
- wynik `ollama ps`: kontekst 32768;

Aktualna konfiguracja providera wynika z oficjalnych dokumentacji:

- https://docs.ollama.com/integrations/opencode
- https://opencode.ai/docs/providers
- https://opencode.ai/docs/cli

## Szybkie komendy

Polecenia są przeznaczone dla PowerShella na Windows 11 i należy je uruchamiać
z katalogu `C:\Users\piotr\UMISI\ai-agent-experiments\sandbox-container`.

1. Zbuduj obraz i postaw kontener w tle:

```bash
docker compose up --detach --build opencode
```

2. Zburz kontenery i sieć projektu:

```bash
docker compose down --remove-orphans
```

3. Znajdź działający kontener odpowiednikiem `grep` i wejdź do jego shella:

```bash
$containerName = (docker ps --format "{{.Names}}" | Select-String "^opencode-ollama-poc-opencode" | Select-Object -First 1).Line; if (-not $containerName) { throw "Nie znaleziono działającego kontenera OpenCode." }; docker exec -it $containerName sh
```

4. Uruchom jednorazowy kontener i od razu wejdź do CLI OpenCode:

```bash
docker compose run --rm opencode
```
