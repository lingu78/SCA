#!/bin/bash
# Kontrollerar att appens texter finns på svenska (sv) och norska (nb).
#
# Xcode plockar ut alla texter ur koden, samma som Product > Export
# Localizations. Nya texter läggs då in i SCA/Localizable.xcstrings, och
# Xcode skriver om filen i sin egen ordning. Kör skriptet, fyll i
# översättningarna och committa katalogen.
# Skriver ut texter som saknar översättning och avslutar med fel om det finns
# några. Texter som inte längre finns i koden (stale) skrivs ut som en
# varning. Kör på en Mac med Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
out="build/localizations"
rm -rf "$out"
mkdir -p "$out"
if ! xcodebuild -exportLocalizations -project SCA.xcodeproj -localizationPath "$out" \
  -exportLanguage sv -exportLanguage nb > "$out/export.log" 2>&1; then
  tail -30 "$out/export.log"
  echo "Exporten misslyckades. Hela loggen: $out/export.log"
  exit 1
fi
python3 - "$out" <<'PY'
import glob
import json
import sys
import xml.etree.ElementTree as ET

ns = "{urn:oasis:names:tc:xliff:document:1.2}"
missing = 0
for path in sorted(glob.glob(sys.argv[1] + "/*.xcloc/Localized Contents/*.xliff")):
    lang = path.rsplit("/", 1)[-1].rsplit(".", 1)[0]
    for unit in ET.parse(path).getroot().iter(ns + "trans-unit"):
        if unit.get("translate") == "no":
            continue
        target = unit.find(ns + "target")
        text = (target.text or "").strip() if target is not None else ""
        state = target.get("state") if target is not None else None
        if not text or state in ("new", "needs-translation"):
            source = unit.find(ns + "source")
            source = (source.text or "") if source is not None else ""
            hint = "  (tom text, t.ex. Text(\"\") eller TextField(\"\") i koden)" if not source else ""
            print(f"{lang}: {source!r}{hint}")
            missing += 1

catalog = json.load(open("SCA/Localizable.xcstrings", encoding="utf-8"))
for key, entry in catalog["strings"].items():
    if entry.get("extractionState") == "stale":
        print(f"Varning: {key!r} finns inte längre i koden. Ta bort den ur katalogen, eller sätt extractionState till manual om den bara används i DEBUG.")
if missing:
    print(f"{missing} texter saknar översättning.")
    sys.exit(1)
print("Alla texter är översatta till svenska och norska.")
PY
