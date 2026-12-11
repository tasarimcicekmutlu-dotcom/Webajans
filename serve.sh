#!/bin/sh
# Siteyi derler ve yerel sunucuyu başlatır:
#   Site:            http://localhost:8080
#   Yönetim paneli:  http://localhost:8080/yonetim   (ilk kez: ruby server/setup-admin.rb)
#   Teklif formu:    /api/teklif (talepler panelde listelenir)
# Kullanım: sh serve.sh [port]
cd "$(dirname "$0")"
ruby build.rb || exit 1
# DEV_SELF_FRAMING: yalnızca yerelde, test araçlarının sayfaları çerçeve içinde açabilmesi için (yayında kullanmayın)
DEV_SELF_FRAMING=1 exec ruby server/app.rb "${1:-8080}"
