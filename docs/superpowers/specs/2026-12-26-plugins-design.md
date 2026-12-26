# Wtyczki: efekty dźwięku (Audio Unit)

Zlecone 2026-12-26 („Zrób obsługę pluginów”, wybrane „Efekty dźwięku”).
Cel: rozbudowa brzmienia bez przerabiania programu, jak wtyczki DSP w AIMP.

## Podejścia
1. **Audio Unit (wybrane)** — standard macOS, gotowe wtyczki innych firm; tylko dźwięk, bez VST.
2. Skrypty JavaScript — łatwe do pisania, reagują na zdarzenia; nie przetworzą dźwięku.
3. Skompilowane wtyczki Reverbirda — największe możliwości; wymagają SDK, błąd wtyczki wywala program.

## Zachowanie
- Ustawienia → Wtyczki: lista zainstalowanych efektów, dodawanie, włączanie, wyłączanie, kolejność, usuwanie.
- Każda włączona wtyczka ma własne okno (widok wtyczki albo ogólne pokrętła systemu).
- Tor: … → korektor → wtyczki (od góry listy) → głośność. Zmiana listy nie przerywa grania.
- Lista i ustawienia wtyczek przetrwają restart.
- Wtyczka, której nie da się włączyć (usunięta z systemu, nieobsługiwany format), zostaje na liście wyłączona.
- Wtyczka jest „na próbie”, dopóki nie zagra 3 s; jeśli program w tym czasie padnie, przy starcie jest wyłączona.
  Zwykłe zamknięcie programu kończy próbę.

## Poza zakresem
VST, skrypty, wtyczki wejściowe i wizualizacje.
