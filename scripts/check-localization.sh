#!/bin/bash
# Kontrollerar att appens texter finns på svenska (sv) och norska (nb).
#
# Xcode plockar ut alla texter ur koden, samma som Product > Export
# Localizations. Nya texter läggs då in i SCA/Localizable.xcstrings, så kör
# skriptet, fyll i översättningarna och committa katalogen.
# Skriver ut texter som saknar översättning och avslutar med fel om det finns
# några. Kör på en Mac med Xcode.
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
            print(f"{lang}: {unit.find(ns + 'source').text!r}")
            missing += 1
if missing:
    print(f"{missing} texter saknar översättning.")
    sys.exit(1)
print("Alla texter är översatta till svenska och norska.")
PY
