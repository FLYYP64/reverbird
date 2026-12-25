#!/bin/sh
# Same Command Line Tools: czasem nie znajdują wtyczki testów, więc wskazujemy ją jawnie.
# --no-parallel: część testów mierzy czas odtwarzania, a równoległe testy blokują główny wątek.
cd "$(dirname "$0")" && exec swift test --no-parallel -Xswiftc -plugin-path -Xswiftc "$(xcode-select -p)/usr/lib/swift/host/plugins/testing" "$@"
