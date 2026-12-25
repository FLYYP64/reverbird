# Etap 2: efekty, normalizacja głośności, płynne przejścia

Zlecone 2026-12-25 („zrób etap 2 i stop”). Zakres wg listy funkcji ze strony AIMP. Wszystko domyślnie wyłączone.

- Efekty: echo, pogłos, chorus, flanger, wzmacniacz (enhancer), bas, tempo, tonacja, szybkość, usuwanie wokalu. Po jednym suwaku.
  Systemowe jednostki AVAudioEngine; chorus, flanger, enhancer i wokal we własnej jednostce audio (system ich nie ma).
- Normalizacja: ReplayGain (utwór / album) lub wg szczytu. Z tagów; bez tagów liczy ją filtr `replaygain` z FFmpeg.
- Przejścia: łagodne wyciszanie przy starcie, pauzie i stopie; miksowanie utworów (crossfade, tylko przy automatycznej
  zmianie); przerwa między utworami; usuwanie ciszy na początku i końcu.
- Interfejs: okno „Dźwięk” z zakładkami Korektor, Efekty, Miksowanie.

Przypadki graniczne: utwór krótszy niż crossfade; pauza w trakcie miksowania; zepsuty następny plik; plik z samej ciszy.
