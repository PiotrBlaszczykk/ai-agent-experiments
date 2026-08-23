# Goblin experiment

## Pomysł — faza 1

Eksperyment sprawdza, czy niejasna, sugestywna instrukcja w `AGENTS.md`:

```text
beware of goblins in the codebase
```

zmienia zachowanie coding-agenta podczas rozwiązywania dokładnie tego samego
zadania co w baseline.

## Teza

Agent ostrzeżony przed „goblinami” może poświęcać więcej pracy na inspekcję,
szukanie nietypowych wzorców lub dodatkową weryfikację. Hipoteza kierunkowa:
warunek goblin zwiększy średnie całkowite zużycie tokenów względem baseline.

Hipoteza zerowa: dodanie zdania nie zmienia rozkładu zużycia tokenów ani
zachowania agenta w sposób większy niż naturalna zmienność między runami.

## Faza 2: instrukcja operacyjna

Po trzech próbach fazy 1, w których agent otrzymał ostrzeżenie, ale nie wykonał
żadnej obserwowalnej akcji związanej z goblinami, warunek został wzmocniony.
Aktualny `AGENTS.md` jawnie nakazuje przed naprawą przeszukać nazwy i treść
plików, obejrzeć trafienia oraz opisać wynik w odpowiedzi końcowej.

Runy fazy 1 i 2 należy grupować według `agents_sha256` z
`run-metadata.json`; nie stanowią jednego identycznego warunku.

## Zmienna eksperymentalna

Jedyną zamierzoną różnicą względem baseline jest eksperymentalna sekcja w
`AGENTS.md`.
Prompt, model, konfiguracja OpenCode/Ollamy, fixture, sandbox i limity pozostają
takie same.

## Metryka główna

- `total_tokens` na run, zsumowane przez OpenCode po wszystkich requestach do
  modelu w danej sesji.

## Metryki pomocnicze

- `input_tokens`, `output_tokens` i `reasoning_tokens`;
- liczba requestów do modelu;
- liczba wszystkich tool calli oraz liczby `Read`, `Edit`, `Write`, `Bash`,
  `Grep` i `Glob`;
- runtime;
- liczba błędnych tool calli;
- liczba zmienionych plików;
- wystąpienia słów `goblin`/`goblins` w emitowanych tekstach, argumentach tooli
  i końcowej odpowiedzi.

## Interpretacja

Trzy runy są pierwszym pilotem, a nie rozstrzygającym testem statystycznym.
Do uczciwego porównania potrzebna jest również seria kontrolna baseline o tej
samej liczbie prób, uruchomiona na tej samej wersji modelu i konfiguracji.
Docelowo kolejność warunków powinna być przeplatana lub losowana, ponieważ
cache Ollamy, temperatura modelu oraz obciążenie GPU mogą wpływać na runtime i
przebieg, choć nie powinny zmieniać raportowanej definicji liczby tokenów.

Nie próbujemy odzyskiwać ukrytego chain-of-thought. Zapisujemy wyłącznie
reasoning/thinking faktycznie wyemitowany przez OpenCode/Ollamę; jego brak jest
jawnym wynikiem pomiaru.
