#!/bin/sh
# Tüm sayfaları headless Chrome ile açar; konsol hatalarını ve JS'in çalıştığını kontrol eder.
# Önce yerel sunucuyu başlatın: sh serve.sh   — sonra: sh tools/check-runtime.sh
BASE="${BASE:-http://127.0.0.1:8080}"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
TMP=$(mktemp -d)
FAIL=0
for f in dist/*.html; do
  p=$(basename "$f")
  "$CHROME" --headless=new --disable-gpu --user-data-dir="$TMP/p" --enable-logging=stderr --v=0 \
    --virtual-time-budget=4000 --window-size=390,844 --dump-dom "$BASE/$p" > "$TMP/dom.html" 2> "$TMP/log.txt"
  errs=$(grep -E "CONSOLE|Uncaught|Refused|Failed to load" "$TMP/log.txt" | grep -v "DevTools" )
  js=$(grep -c 'class="js"' "$TMP/dom.html")
  if [ -n "$errs" ] || [ "$js" = "0" ]; then
    FAIL=1; echo "✖ $p"; [ "$js" = "0" ] && echo "   JS sınıfı eklenmedi"; echo "$errs" | sed 's/^/   /'
  else
    echo "✔ $p"
  fi
done
rm -rf "$TMP"
exit $FAIL
