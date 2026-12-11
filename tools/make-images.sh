#!/bin/sh
# Favicon, uygulama ikonları ve sosyal medya görselini Google Chrome (headless) ile üretir.
# Kullanım: sh tools/make-images.sh   (proje kök klasöründen)
set -e
cd "$(dirname "$0")/.."
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
OUT=src/assets/img
TMP=$(mktemp -d)
shot() { # $1 html  $2 genişlik  $3 yükseklik  $4 çıktı
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --user-data-dir="$TMP/profile" --default-background-color=00000000 \
    --window-size="$2,$3" --screenshot="$4" "file://$PWD/$1" >/dev/null 2>&1
}
shot tools/og-image.html 1200 630 "$OUT/og-image.png"
shot tools/icon.html 512 512 "$OUT/icon-512.png"
# Küçük boyutlar 512 px kaynaktan ölçeklenir (Chrome'un minimum pencere genişliği nedeniyle)
sips -z 192 192 "$OUT/icon-512.png" --out "$OUT/icon-192.png" >/dev/null
sips -z 180 180 "$OUT/icon-512.png" --out "$OUT/apple-touch-icon.png" >/dev/null
sips -z 32 32 "$OUT/icon-512.png" --out "$TMP/favicon-32.png" >/dev/null
# PNG gömülü .ico dosyası (tüm modern tarayıcılar destekler)
ruby -e 'png=File.binread(ARGV[0]); File.binwrite(ARGV[1], [0,1,1].pack("v3") + [32,32,0,0,1,32,png.bytesize,22].pack("C4v2V2") + png)' "$TMP/favicon-32.png" "$OUT/favicon.ico"
rm -rf "$TMP"
echo "Görseller üretildi: $OUT"
