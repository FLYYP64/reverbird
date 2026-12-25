#!/bin/sh
# Sprawdza, czy każdy napis z programu ma angielskie tłumaczenie (klucze wyciąga kompilator).
cd "$(dirname "$0")"
work=$(mktemp -d)
swift build --scratch-path "$work/build" -Xswiftc -emit-localized-strings \
    -Xswiftc -emit-localized-strings-path -Xswiftc "$work" >/dev/null 2>&1 || { echo "Błąd budowania"; exit 1; }
python3 -I - "$work" <<'PY'
import glob, json, re, sys
table = open('Resources/en.lproj/Localizable.strings', encoding='utf-8').read()
known = {k.replace('\\"', '"').replace('\\\\', '\\') for k in re.findall(r'^"((?:[^"\\]|\\.)*)" = ', table, re.M)}
used = {item['key'] for f in glob.glob(sys.argv[1] + '/*.stringsdata')
        for items in json.load(open(f)).get('tables', {}).values() for item in items}
missing = sorted(k for k in used - known if k)
for key in missing: print('brak tłumaczenia:', key)
print(f'{len(used)} napisów, brakuje {len(missing)}')
sys.exit(1 if missing else 0)
PY
status=$?
rm -rf "$work"
exit $status
