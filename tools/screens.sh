#!/bin/sh
# Ekran görüntüsü testleri. Kullanım: sh tools/screens.sh <çıktı-klasörü> "ad|sayfa?parametreler|pencere-genişliği,yükseklik" ...
# Yerel sunucu çalışıyor olmalı (sh serve.sh).
OUT="$1"; shift; mkdir -p "$OUT"
BASE="${BASE:-http://127.0.0.1:8080}"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
cp "$(dirname "$0")/harness.html" dist/__harness.html
TMP=$(mktemp -d)
for spec in "$@"; do
  name=${spec%%|*}; rest=${spec#*|}; query=${rest%%|*}; size=${rest##*|}
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --user-data-dir="$TMP/p" --virtual-time-budget=3000 --force-device-scale-factor=${SCALE:-1} \
    --window-size="$size" --screenshot="$OUT/$name.png" "$BASE/__harness.html?$query" >/dev/null 2>&1
done
rm -rf "$TMP" dist/__harness.html
