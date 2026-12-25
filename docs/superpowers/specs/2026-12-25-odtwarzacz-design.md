# Odtwarzacz — projekt

**Cel:** mały, szybki odtwarzacz plików z dysku na macOS w duchu AIMP (więcej niż play/pauza, bez biblioteki multimediów).

**Zakres:** przeciąganie plików i folderów; MP3, AAC/M4A, ALAC, FLAC, WAV, AIFF; kilka playlist w zakładkach z wyszukiwaniem i sortowaniem, zapamiętywane; losowanie i powtarzanie; 10-pasmowy korektor z presetami; wizualizacja widma; okładka i dane utworu; klawisze multimedialne i Centrum sterowania; jedno ciemne, zwarte okno; interfejs po polsku.

**Poza zakresem:** skórki, edycja tagów, radio, biblioteka albumów, OGG, APE.

**Podejścia:** (1) natywnie, Swift + SwiftUI + AVAudioEngine — wybrane: małe, korektor i widmo z systemu, klawisze multimedialne; (2) Electron — duży i ciężki; (3) Python + Qt — trudniejsza integracja z macOS.
