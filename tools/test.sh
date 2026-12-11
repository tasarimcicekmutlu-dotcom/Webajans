#!/bin/sh
# Tam test: build + konsol hataları + davranış testleri + yerleşim kontrolü + sunucu/panel güvenlik testleri.
# Yerel sunucu çalışıyor olmalı: sh serve.sh  (başka bir terminalde)
cd "$(dirname "$0")/.."
BASE="${BASE:-http://127.0.0.1:8080}"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
ruby build.rb || exit 1
echo "\n— Konsol hataları"
sh tools/check-runtime.sh || FAIL=1
echo "\n— Davranış testleri"
cp tools/probe.html dist/__probe.html
TMP=$(mktemp -d)
"$CHROME" --headless=new --disable-gpu --user-data-dir="$TMP/p" --virtual-time-budget=20000 --dump-dom "$BASE/__probe.html" 2>/dev/null \
  | sed -n '/<pre id="out">/,/<\/pre>/p' | sed 's/<[^>]*>//g' | sed '/^$/d' > "$TMP/res.txt"
rm -f dist/__probe.html
sed 's/^PASS/✔/; s/^FAIL/✖/' "$TMP/res.txt"
grep -q "^FAIL" "$TMP/res.txt" && FAIL=1
[ -s "$TMP/res.txt" ] || { echo "✖ Davranış testleri çalıştırılamadı"; FAIL=1; }
rm -rf "$TMP"
echo "\n— Yerleşim / görünürlük (mobil · tablet · masaüstü)"
BASE="$BASE" CHROME="$CHROME" ruby tools/check-layout.rb || FAIL=1
echo "\n— Sunucu, teklif formu API ve yönetim paneli (geçici kopya üzerinde)"
SRV_OUT=$(mktemp)
ruby tools/test-server.rb > "$SRV_OUT" 2>&1; SRV_RC=$?
grep -v "^\s*•\|^⚠\|^$" "$SRV_OUT"; rm -f "$SRV_OUT"
[ $SRV_RC -eq 0 ] || FAIL=1
echo "\n— Render benzetimi: 0.0.0.0 + PORT, kalıcı disk, HTTPS, yeniden deploy sonrası veri (geçici kopya)"
RND_OUT=$(mktemp)
ruby tools/test-render.rb > "$RND_OUT" 2>&1; RND_RC=$?
grep -v "^$" "$RND_OUT" | grep -v "^—\|^✔" ; grep -c "^✔" "$RND_OUT" | sed "s/$/ kontrol başarılı/"; rm -f "$RND_OUT"
[ $RND_RC -eq 0 ] || FAIL=1
[ -z "$FAIL" ] && echo "\nTüm testler başarılı." || { echo "\nBaşarısız test var."; exit 1; }
