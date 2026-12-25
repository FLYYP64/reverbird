# Odtwarzacz Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans (wykonanie w tej sesji).

**Goal:** Odtwarzacz.app według projektu.
**Architecture:** `PlayerCore` (czysta logika, testowana) i `Odtwarzacz` (silnik audio, model, widoki).
**Tech Stack:** Swift 6.4, SwiftPM, SwiftUI, AVAudioEngine, Accelerate, MediaPlayer.
**Spec:** docs/superpowers/specs/2026-12-25-odtwarzacz-design.md

## Global Constraints
- macOS 14+; bez zewnętrznych zależności; tylko Command Line Tools (bez `@State` i innych makr SwiftUI).
- Interfejs po polsku.

## Review Focus
- Uszkodzony/brakujący plik: pomiń z komunikatem; gdy wszystkie są złe, zatrzymaj (bez pętli).
- Uszkodzony plik stanu: start pusty, kopia `.bak`.
- Usunięcie grającego utworu: gra dalej, „następny” idzie od jego miejsca.
- Ten sam plik dwa razy na liście: dwie osobne pozycje.
- Zmiana wyjścia audio (słuchawki): odtwarzanie nie umiera.

## Task 1: PlayerCore
Track, Playlist, PlayOrder (następny/poprzedni, losowanie, powtarzanie), AudioFiles.collect(urls), Library + zapis JSON, presety EQ, pasma widma. Testy w Tests/PlayerCoreTests; `swift test`.
## Task 2: AudioEngine (odtwarzanie, przewijanie, głośność, EQ, FFT)
Test integracyjny: wygenerowany WAV, odtworzenie i przewinięcie.
## Task 3: Model, widoki, klawisze multimedialne
## Task 4: build.sh -> Odtwarzacz.app; uruchomienie i sprawdzenie
