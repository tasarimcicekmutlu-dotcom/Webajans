# WebAjans — Dijital Ajans Portföy Sitesi

Hızlı, bağımlılıksız bir ajans sitesi ve yalnızca site sahibinin kullandığı bir yönetim paneli.
Sayfalar `src/` klasöründe, içerik `content/` klasöründe tutulur; `build.rb` her şeyi `dist/` klasörüne
yayına hazır statik dosyalar olarak derler. `server/` klasöründeki küçük Ruby sunucusu siteyi sunar,
teklif formunu karşılar ve yönetim panelini çalıştırır. Müşteri üyeliği / müşteri paneli **yoktur**.

## Hızlı başlangıç

```sh
ruby server/setup-admin.rb   # bir kez: yönetici hesabını oluşturur (kullanıcı adı, parola, isteğe bağlı 2FA)
sh serve.sh                  # derler ve başlatır → http://localhost:8080  ·  panel: http://localhost:8080/yonetim
ruby build.rb                # yalnızca build (çıktı: dist/)
ruby build.rb --strict       # yer tutucu bilgi kaldıysa hata verir (yayın öncesi kontrol)
sh tools/test.sh             # tüm testler (sunucu açıkken): build, konsol hataları, davranış,
                             #   mobil/tablet/masaüstü yerleşim, sunucu + panel güvenliği
```

Gereken: macOS'ta hazır gelen Ruby (2.6+). Testler ve görsel üretimi için Google Chrome.

## Yönetim paneli (`/yonetim`)

| Bölüm | Ne yönetilir |
|---|---|
| Genel Bakış | Yayın öncesi eksik/örnek bilgiler listesi, GA4 / Search Console durumu, okunmamış talepler |
| Teklif Talepleri | Sitedeki teklif ve iletişim formlarından gelen talepler (okundu/okunmadı, sil) |
| Projeler | Portföy: görsel, açıklama (Markdown), teknolojiler, canlı site bağlantısı, kategori (Kurumsal Firma, Çiçekçi, Pet Shop, Restoran & Kafe, E-Ticaret, Özel Yazılım, SEO & Reklam). Her proje için `/projeler/<adres>.html` detay sayfası |
| Referanslar | Firma adı, logo, sektör, web sitesi — en az bir kayıt varsa “Referanslarımız” bölümü görünür |
| Müşteri Yorumları | Yalnızca “yayın izni alındı” işaretli gerçek yorumlar sitede yayınlanır |
| Blog | Yazılar (Markdown). İlk yazı yayınlanınca menüye “Blog” eklenir, `/blog.html` ve `/blog/<adres>.html` oluşur |
| Hizmet Kartları | Ana sayfadaki hizmet kartları (başlık, ikon, açıklama, bağlantı) |
| Rakamlar | Hakkımızda sayfasındaki sayaçlar (yalnızca doğrulanabilir değerler) |
| Sayfa SEO | Her sayfanın Google başlığı ve açıklaması |
| Firma Bilgileri | `site.config.json`: unvan, alan adı, iletişim, sosyal medya, GA4, Search Console, form adresi |
| Güvenlik | Parola değiştirme, iki adımlı doğrulama (Authenticator), oturumları kapatma, son işlemler |

Her kayıt kaydedildiğinde site otomatik olarak yeniden oluşturulur. Build hata verirse yayındaki
`dist/` değişmez ve panel hatayı gösterir. Her değişiklikten önce `data/yedekler/` klasörüne yedek alınır.

### Güvenlik

- Parola PBKDF2-HMAC-SHA256 (310.000 tur, rastgele tuz) ile saklanır; düz metin hiçbir yerde tutulmaz.
  İlk hesap yalnızca terminalden (`ruby server/setup-admin.rb`) oluşturulabilir; web'den kurulum yoktur.
- Parola kuralı: en az 12 karakter; büyük/küçük harf, rakam, sembolden en az üçü.
- İsteğe bağlı iki adımlı doğrulama (TOTP — Google/Microsoft Authenticator); aynı kod iki kez kullanılamaz.
- Oturum sunucu tarafında tutulur; çerez `HttpOnly`, `SameSite=Strict`, yalnızca `/yonetim` yolunda,
  HTTPS'te `Secure`. 30 dk hareketsizlik veya 8 saat sonunda kapanır. Parola değişince tüm oturumlar kapanır.
- Her işlemde CSRF belirteci ve Origin kontrolü. Yalnızca GET/POST kabul edilir.
- Kaba kuvvet koruması: IP başına 15 dk'da 5, hesap başına 15 dk'da 10 hatalı deneme → geçici kilit.
- Panel yanıtları: sıkı CSP (satır içi betik yok), `X-Frame-Options: DENY`, `no-store`, `noindex`.
- Görsel yükleme: yalnızca PNG/JPG/WebP (dosya imzasından kontrol), en fazla 5 MB, rastgele dosya adı;
  1920 pikselden geniş görseller otomatik küçültülür (macOS `sips`).
- Giriş denemeleri ve tüm değişiklikler `data/denetim.log` dosyasına yazılır.
- `data/` (hesap, talepler, yedekler, kayıtlar) yalnızca sahibine açık izinlerle tutulur ve **asla** `dist/`'e girmez.

## Teklif formu ve e-posta bildirimi

Formlar varsayılan olarak `/api/teklif` adresine JSON gönderir. Sunucu: alanları yeniden doğrular,
bot tuzağı ve 3 sn kuralını uygular, IP başına 10 dk'da 5 gönderimle sınırlar, talebi
`data/teklifler.json` dosyasına kaydeder ve panelde listeler.

Yeni talepte e-posta almak için sunucuyu şu ortam değişkenleriyle başlatın:

```sh
SMTP_HOST=smtp.alanadiniz.com SMTP_PORT=587 SMTP_USER=bildirim@alanadiniz.com SMTP_PASS='…' \
NOTIFY_TO=siz@alanadiniz.com sh serve.sh
```

Yalnızca statik barındırma (sunucu kodu çalıştırmayan cPanel vb.) kullanacaksanız panelde
Firma Bilgileri → “Form gönderim adresi”ne Formspree gibi bir servisin `https://` adresini yazın.

## Google Analytics 4 ve Search Console

- **GA4:** Panel → Firma Bilgileri → “Google Analytics 4 ölçüm kimliği” (`G-…`). Ziyaretçiye KVKK uyumlu
  çerez bildirimi gösterilir; Analytics yalnızca “Kabul Et” seçilirse yüklenir. CSP otomatik güncellenir.
- **Search Console:** “HTML etiketi” yöntemindeki `content="…"` değerini “Search Console doğrulama kodu”na
  yapıştırın. Doğrulamadan sonra `https://alanadiniz/sitemap.xml` adresini gönderin.

## Klasör yapısı

```
site.config.json     Firma ve iletişim bilgileri, Google kimlikleri, form adresi
content/             Projeler, referanslar, yorumlar, blog, hizmet kartları, rakamlar, sayfa SEO (JSON)
build.rb             Build + doğrulama          lib/catalog.rb   Ortak listeler (kategoriler, ikonlar)
server/              Sunucu, teklif API'si, yönetim paneli (app.rb, setup-admin.rb, lib/, public/)
src/pages/           Sayfalar (başlarında <!--PAGE {...} --> SEO bilgileri)
src/partials/        Header, footer, CTA, WhatsApp butonu
src/assets/          CSS, JS, yazı tipleri, görseller (img/uploads/ = panelden yüklenenler)
tools/               Testler (test.sh, test-server.rb, test-render.rb, smoke-remote.rb) ve görsel üretimi
render.yaml, Gemfile, .ruby-version   Render yapılandırması      lib/paths.rb   yerel / kalıcı disk yolları
data/                Hesap, talepler, yedekler, denetim kaydı — gizli, yayına yüklenmez
dist/                Üretilen site — elle düzenlemeyin
```

### Şablon ifadeleri

`{{ICON:ad}}` · `{{PHONE_DISPLAY}}`, `{{EMAIL}}` … ayar değerleri · `{{BREADCRUMB}}`, `{{CTA}}`, `{{PROJECTS}}`,
`{{PROJECT_FILTERS}}`, `{{SERVICES}}`, `{{REFERENCES}}`, `{{TESTIMONIALS}}`, `{{STATS}}`, `{{BLOG_LIST}}`,
`{{BLOG_PREVIEW}}` · `<!--IF anahtar--> … <!--ENDIF anahtar-->` (`has.projects`, `has.blog`, `has.references`,
`has.ga4` … veya ayar anahtarı; değer boşsa blok çıkarılır).

## Build'in yaptıkları

- Ortak parçaları ve içerikleri birleştirir; proje ve blog detay sayfalarını üretir
- Her sayfaya title, description, canonical, robots, Open Graph, Twitter Card ekler
- Schema.org: ProfessionalService, WebSite, WebPage, BreadcrumbList, Service, FAQPage, CreativeWork, BlogPosting
- `sitemap.xml`, `robots.txt`, `site.webmanifest`, `.htaccess` (Apache/cPanel) ve `_headers` (Netlify/Cloudflare) üretir
- CSS/JS küçültür, önbellek kırıcı sürüm ekler
- **Doğrular:** tek H1, başlık seviyesi atlaması, kırık bağlantı/çapa/görsel, alt etiketi, yinelenen id,
  JSON-LD, yinelenen/eksik title–description, `target=_blank` güvenliği, yinelenen proje/blog adresleri

**Köşeli parantez `[ ... ]` içindeki değerler ve `example.com` yer tutucudur.** Build ve panelin Genel Bakış
sayfası doldurulmamış alanları listeler. Yalnızca gerçek ve doğrulanabilir bilgi girin.

## Yayına alma (hazır olduğunuzda)

1. Panelden tüm firma bilgilerini doldurun; yer tutucu kayıtları gerçek kayıtlarla değiştirin veya silin;
   Ayarlar'da “Yer tutucu bölümleri göster”i kapatın.
2. KVKK metnini (`src/pages/kvkk.html`) hukuk danışmanınıza onaylatın, `"noindex": true` satırını kaldırın.
3. `ruby build.rb --strict`
4. Barındırma türüne göre:
   - **Sunucu (VPS) — form ve panel yayında da çalışır:** projeyi sunucuya kopyalayın, `ruby server/setup-admin.rb`,
     sunucuyu `HOST=127.0.0.1 PORT=8080 TRUST_PROXY=1 COOKIE_SECURE=1 ruby server/app.rb` ile bir servis olarak
     başlatın ve önüne HTTPS'li Nginx/Caddy koyun. Panel erişimini `ADMIN_ALLOW_IPS` ile kendi IP'nize kısıtlamanız önerilir.
   - **Statik barındırma (cPanel vb.):** paneli kendi bilgisayarınızda kullanın; `dist/` klasörünün **içeriğini**
     (gizli `.htaccess` dahil) yükleyin. Form için harici bir form servisi adresi girin (yukarıya bakın).
5. HTTPS çalıştığını doğruladıktan sonra `.htaccess` içindeki HSTS satırını açabilirsiniz.
6. Google Search Console'a `sitemap.xml` adresini gönderin.

## Render'da yayın

Hazır dosyalar: `render.yaml` (Blueprint), `Gemfile`, `.ruby-version` (Ruby 3.3), `lib/paths.rb` (kalıcı disk).

**Neden kalıcı disk?** Render'ın dosya sistemi her deploy/yeniden başlatmada sıfırlanır. Panelden girilen
içerik, yüklenen görseller, yönetici hesabı ve teklif talepleri `WEBAJANS_STATE=/var/data` diskinde tutulur:

```
/var/data/content/           projeler, blog, yorumlar, referanslar, hizmet kartları, rakamlar, sayfa SEO
/var/data/site.config.json   firma bilgileri ve ayarlar
/var/data/uploads/           panelden yüklenen görseller
/var/data/data/              admin.json, teklifler.json, yedekler/, denetim.log (700 / 600 izinli)
```

- İlk açılışta depodaki `content/` ve `site.config.json` diske kopyalanır; **sonrasında disk esastır**.
  Yeni bir kod sürümü yüklemek panelde yaptığınız değişiklikleri ezmez; yalnızca eksik dosya/alanları ekler.
- Site her açılışta diskteki içerikten yeniden oluşturulur (`dist/` geçicidir, sorun değildir).
- Kalıcı disk yalnızca ücretli planlarda vardır; diskli serviste tek sunucu çalışır ve deploy sırasında
  birkaç saniyelik kesinti olur. Ücretsiz planda veriler kaybolacağından kullanılmamalıdır.

**Yayın ortam değişkenleri** (render.yaml'da hazır): `HOST=0.0.0.0` (PORT'u Render verir), `TRUST_PROXY=1`,
`COOKIE_SECURE=1`, `FORCE_HTTPS=1` (HTTP→HTTPS 301 + HSTS), `WEBAJANS_HIDE_PLACEHOLDERS=1` (yer tutucu
proje/yorum/rakam yayında asla görünmez; ticari unvan girilmediyse footer'da marka adı yazılır).
Alan adı (`siteUrl`) girilmediyse canonical ve sitemap Render adresini (`RENDER_EXTERNAL_URL`) kullanır.

**Gizli bilgiler GitHub'a girmez:** `data/` `.gitignore`'dadır; SMTP parolası gibi değerler Render
panelinde (Environment) girilir. Yönetici hesabı ilk deploy'dan sonra Render **Shell** sekmesinde
oluşturulur: `ruby server/setup-admin.rb` (kalıcı diske yazar; sunucuyu yeniden başlatmak gerekmez).

**IP kontrolü:** Giriş kilidi ve form sınırı ziyaretçi IP'sine göre çalışır. Panel → Güvenlik →
“Bağlantı bilgisi”nde kendi IP adresinizi görmelisiniz. 10.x / 172.x gibi bir adres görünüyorsa, tabloda
gerçek IP'nizi gösteren başlığı (örn. `CF-Connecting-IP` veya `True-Client-IP`) `CLIENT_IP_HEADER`
ortam değişkenine yazın.

**Yayın sonrası kontrol:** `ruby tools/smoke-remote.rb https://SITENIZ` (veri kaydetmez).
**Yerelde Render benzetimi:** `ruby tools/test-render.rb` (test.sh içinde de çalışır).

Yazı tipleri (Manrope, Space Grotesk) SIL Open Font License ile lisanslıdır ve yerelden sunulur.
