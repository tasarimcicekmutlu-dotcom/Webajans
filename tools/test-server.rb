# Sunucu, teklif formu API'si ve yönetim paneli için uçtan uca testler.
# Projenin geçici bir KOPYASI üzerinde ayrı bir sunucu başlatır; gerçek içerik ve hesap bilgilerine dokunmaz.
#   ruby tools/test-server.rb
require "net/http"
require "json"
require "tmpdir"
require "fileutils"
require "socket"
require "zlib"
require "uri"
require "rbconfig"

ROOT = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(File.join(ROOT, "server", "lib"))
require "security"

$pass = 0
$fail = []
def check(name, cond, detail = nil)
  if cond
    $pass += 1
    puts "✔ #{name}"
  else
    $fail << name
    puts "✖ #{name}#{detail ? " — #{detail.to_s[0, 300]}" : ''}"
  end
end

def free_port ; s = TCPServer.new("127.0.0.1", 0); p = s.addr[1]; s.close; p; end

# ---- Sahte SMTP sunucusu (e-posta bildirimi testi) ----
SMTP_PORT = free_port
$mails = []
smtp = TCPServer.new("127.0.0.1", SMTP_PORT)
Thread.new do
  loop do
    c = smtp.accept
    Thread.new(c) do |s|
      s.write "220 test ESMTP\r\n"
      data = nil
      while (l = s.gets)
        if data
          if l == ".\r\n" then $mails << data.force_encoding("UTF-8"); data = nil; s.write "250 OK\r\n" else data << l end
        elsif l =~ /\AEHLO|\AHELO/i then s.write "250 test\r\n"
        elsif l =~ /\ADATA/i then data = +""; s.write "354 go\r\n"
        elsif l =~ /\AQUIT/i then s.write "221 bye\r\n"; break
        else s.write "250 OK\r\n"
        end
      end
      s.close
    end
  end
end

# ---- Projenin geçici kopyası ----
TMP = Dir.mktmpdir("webajans-test")
%w[build.rb lib src content server site.config.json].each { |f| FileUtils.cp_r(File.join(ROOT, f), TMP) }
DATA = File.join(TMP, "data")
USER = "sahip_test"
PASS = "Test-Parolasi-2026!"
Security::Account.new(File.join(DATA, "admin.json")).create(USER, PASS)
PORT = free_port
BASE = "http://127.0.0.1:#{PORT}"
env = { "PORT" => PORT.to_s, "WEBAJANS_DATA" => DATA, "SMTP_HOST" => "127.0.0.1", "SMTP_PORT" => SMTP_PORT.to_s,
        "SMTP_TLS" => "0", "NOTIFY_TO" => "sahip@ornek.test", "SMTP_FROM" => "site@ornek.test" }
log = File.join(TMP, "server.log")
pid = spawn(env, RbConfig.ruby, File.join(TMP, "server", "app.rb"), chdir: TMP, out: log, err: log)
at_exit do
  Process.kill("TERM", pid) rescue nil
  Process.wait(pid) rescue nil
  FileUtils.rm_rf(TMP)
end
60.times { break if (TCPSocket.new("127.0.0.1", PORT).close rescue false) != false; sleep 0.25 }

# ---- HTTP yardımcıları ----
$jar = {}
def req(method, path, body: nil, headers: {}, form: nil, multipart: nil, json: nil, cookies: true)
  uri = URI(BASE + path)
  klass = { "GET" => Net::HTTP::Get, "POST" => Net::HTTP::Post, "PUT" => Net::HTTP::Put, "HEAD" => Net::HTTP::Head }[method]
  r = klass.new(uri)
  r["Cookie"] = $jar.map { |k, v| "#{k}=#{v}" }.join("; ") if cookies && !$jar.empty?
  headers.each { |k, v| r[k] = v }
  if form then r.set_form_data(form)
  elsif multipart then r.set_form(multipart.map { |k, v, *o| [k.b, v.to_s.b, *o] }, "multipart/form-data")
  elsif json then r["Content-Type"] = "application/json"; r.body = json.is_a?(String) ? json : JSON.generate(json)
  elsif body then r.body = body
  end
  res = Net::HTTP.start(uri.host, uri.port) { |h| h.request(r) }
  Array(res.get_fields("set-cookie")).each do |c|
    k, v = c.split(";").first.split("=", 2)
    if c =~ /Max-Age=0/ then $jar.delete(k) else $jar[k] = v end
  end
  res
end
def get(p, **o) ; req("GET", p, **o); end
def post(p, **o) ; req("POST", p, **o); end
def csrf(html) ; html[/name="_csrf" value="([^"]+)"/, 1]; end
def page_csrf(path) ; csrf(get(path).body.to_s.force_encoding("UTF-8")); end
def body(res) ; res.body.to_s.force_encoding("UTF-8"); end

def png(w, h)
  raw = (+"").b
  h.times { raw << "\x00".b << ("\xff\x6a\x00".b * w) }
  chunk = ->(t, d) { [d.bytesize].pack("N") + t + d + [Zlib.crc32(t + d)].pack("N") }
  "\x89PNG\r\n\x1A\n".b + chunk["IHDR", [w, h, 8, 2, 0, 0, 0].pack("NNCCCCC")] + chunk["IDAT", Zlib::Deflate.deflate(raw)] + chunk["IEND", ""]
end

VALID = { "ad" => "Ayşe Yılmaz", "telefon" => "0532 123 45 67", "eposta" => "ayse@ornek.test", "firma" => "Ornek",
          "hizmet" => "E-Ticaret Sitesi", "mesaj" => "Çiçekçi dükkanım için e-ticaret sitesi istiyorum.", "kvkk" => "Evet",
          "form" => "Yeni Teklif Talebi", "_hp" => "", "_sure" => 9000 }
ORIGIN = { "Origin" => BASE }

puts "\n— Statik site"
r = get("/")
check("Ana sayfa 200", r.code == "200")
check("Güvenlik başlıkları (CSP, X-Frame-Options, nosniff)", r["Content-Security-Policy"].to_s.include?("default-src 'self'") && r["X-Frame-Options"] == "DENY" && r["X-Content-Type-Options"] == "nosniff", r.to_hash.keys)
check("Olmayan sayfa → 404 + özel 404 sayfası", (r = get("/olmayan-sayfa.html")).code == "404" && body(r).include?("404"))
check(".htaccess dışarı verilmiyor", get("/.htaccess").code != "200")
check("data/ klasörü (hesap, talepler) web'den erişilemez", get("/data/admin.json").code == "404" && get("/../data/admin.json").code != "200")
check("Statik siteye POST → 405", post("/index.html", body: "x").code == "405")
check("Form gönderim adresi sayfaya işlendi", body(get("/teklif-al.html")).include?('data-form-endpoint="/api/teklif"'))
check("WhatsApp butonu tüm sayfalarda", %w[/ /hakkimizda.html /e-ticaret.html /projelerimiz.html /iletisim.html /teklif-al.html /kvkk.html /olmayan.html].all? { |p| body(get(p)).include?('class="whatsapp"') })

puts "\n— Teklif formu API (/api/teklif)"
check("GET → 405", get("/api/teklif").code == "405")
check("JSON olmayan istek → 415", post("/api/teklif", form: { "a" => "b" }).code == "415")
r = post("/api/teklif", json: VALID.merge("ad" => "", "telefon" => "123", "eposta" => "x@", "mesaj" => "kısa", "kvkk" => "Hayır", "hizmet" => ""), headers: ORIGIN)
errs = (JSON.parse(r.body)["errors"] rescue {})
check("Geçersiz veri → 422 ve alan hataları", r.code == "422" && %w[ad telefon eposta mesaj kvkk hizmet].all? { |k| errs.key?(k) }, r.body)
check("Başka siteden gönderim (Origin) → 403", post("/api/teklif", json: VALID, headers: { "Origin" => "https://kotu-site.test" }).code == "403")
check("Çok büyük istek → 413", post("/api/teklif", json: VALID.merge("mesaj" => "a" * 25_000), headers: ORIGIN).code == "413")
r = post("/api/teklif", json: VALID, headers: ORIGIN)
check("Geçerli talep → 200", r.code == "200" && JSON.parse(r.body)["ok"], r.body)
saved = JSON.parse(File.read(File.join(DATA, "teklifler.json")))
check("Talep kaydedildi (Türkçe karakterler korunarak)", saved.size == 1 && saved[0]["ad"] == "Ayşe Yılmaz" && saved[0]["read"] == false)
check("Kayıt dosyası yalnızca sahibine açık (600)", (File.stat(File.join(DATA, "teklifler.json")).mode & 0o777) == 0o600)
post("/api/teklif", json: VALID.merge("_hp" => "http://spam.test"), headers: ORIGIN)
post("/api/teklif", json: VALID.merge("_sure" => 400), headers: ORIGIN)
check("Bot tuzağı / çok hızlı gönderim kaydedilmiyor", JSON.parse(File.read(File.join(DATA, "teklifler.json"))).size == 1)
sleep 1.5
check("E-posta bildirimi gönderildi (SMTP)", $mails.any? { |m| m.include?("Ayşe Yılmaz") && m.include?("Reply-To: ayse@ornek.test") }, "#{$mails.size} posta")
4.times { post("/api/teklif", json: VALID, headers: ORIGIN) }
check("Aynı IP'den 10 dk'da 6. gönderim → 429", post("/api/teklif", json: VALID, headers: ORIGIN).code == "429")

puts "\n— Yönetim paneli: giriş güvenliği"
r = get("/yonetim")
check("Girişsiz erişim → giriş sayfasına yönlendirme", r.code == "303" && r["Location"].to_s.end_with?("/yonetim/giris"))
r = get("/yonetim/giris")
pre = r.get_fields("set-cookie").to_a.join
check("Giriş sayfası: noindex, no-store, sıkı CSP", r["X-Robots-Tag"].to_s.include?("noindex") && r["Cache-Control"] == "no-store" && r["Content-Security-Policy"].to_s.include?("default-src 'none'"))
check("Giriş öncesi çerez HttpOnly + SameSite=Strict", pre.include?("HttpOnly") && pre.include?("SameSite=Strict"))
token = csrf(body(r))
check("CSRF belirteci olmadan giriş → 403", post("/yonetim/giris", form: { "kullanici" => USER, "parola" => PASS }).code == "403")
check("Yanlış parola → 401", post("/yonetim/giris", form: { "_csrf" => token, "kullanici" => USER, "parola" => "yanlis-parola" }).code == "401")
check("Panel içi POST oturumsuz → 403", post("/yonetim/ayarlar", form: { "brand" => "x" }).code == "403")
r = post("/yonetim/giris", form: { "_csrf" => token, "kullanici" => USER, "parola" => PASS }, headers: ORIGIN)
sc = r.get_fields("set-cookie").to_a.join
check("Doğru bilgilerle giriş → 303", r.code == "303" && r["Location"].to_s.end_with?("/yonetim/"))
check("Oturum çerezi HttpOnly + SameSite=Strict + yalnızca /yonetim", sc.include?("wa_admin=") && sc.include?("HttpOnly") && sc.include?("SameSite=Strict") && sc.include?("Path=/yonetim"))
r = get("/yonetim/")
check("Genel bakış açılıyor, eksik bilgiler listeleniyor", r.code == "200" && body(r).include?("Yayın öncesi eksik bilgiler") && body(r).include?("Ticari unvan"))
check("Hesap dosyasında parola düz metin değil", !File.read(File.join(DATA, "admin.json")).include?(PASS) && (File.stat(File.join(DATA, "admin.json")).mode & 0o777) == 0o600)
check("CSRF belirteci olmadan panel işlemi → 403", post("/yonetim/yayinla", form: {}).code == "403")
c = page_csrf("/yonetim/")
check("Başka siteden (Origin) panel işlemi → 403", post("/yonetim/yayinla", form: { "_csrf" => c }, headers: { "Origin" => "https://kotu-site.test" }).code == "403")
check("PUT gibi diğer yöntemler → 405", req("PUT", "/yonetim/ayarlar", body: "x").code == "405")
check("Teklif talebi panelde listeleniyor", body(get("/yonetim/teklifler")).include?("Ayşe Yılmaz"))

puts "\n— Yönetim paneli: içerik yönetimi"
c = page_csrf("/yonetim/icerik/projects/yeni")
r = post("/yonetim/icerik/projects/kaydet", headers: ORIGIN, multipart: [
  ["_csrf", c], ["id", ""], ["published", "1"], ["featured", "1"], ["title", "Test Çiçek Evi <script>alert(1)</script>"], ["slug", ""],
  ["client", "Test Müşterisi"], ["category", "cicekci"], ["tags", "E-Ticaret, WooCommerce"], ["summary", "Online çiçek siparişi için mobil uyumlu e-ticaret sitesi."],
  ["description", "## Hedef\n\nSiparişleri **kolaylaştırmak**.\n\n- Aynı gün teslimat\n- Kapıda ödeme"], ["technologies", "WordPress, WooCommerce, PHP"],
  ["image__file", png(64, 40), { filename: "ekran.png", content_type: "image/png" }], ["imageAlt", ""], ["url", "https://ornek-cicek.test"],
  ["result", ""], ["year", "2026"], ["theme", "orange"], ["seoTitle", ""], ["seoDescription", ""],
])
check("Görselli proje kaydedildi → 303", r.code == "303", "#{r.code} #{body(r)[/flash err[^<]*<[^<]*/]}")
detail = get("/projeler/test-cicek-evi-script-alert-1-script.html")
d = body(detail)
check("Proje detay sayfası oluşturuldu", detail.code == "200", detail.code)
check("Detay: görsel (boyutlu), teknoloji, canlı site bağlantısı", d =~ %r{<img src="/assets/img/uploads/projects-[\w-]+\.png" alt="[^"]+" width="64" height="40"} && d.include?("WooCommerce") && d.include?('href="https://ornek-cicek.test"'), d[/<main.*<\/main>/m].to_s[0, 400])
check("Detay: XSS etkisiz (başlık kaçışlı)", !d.include?("<script>alert(1)</script>") && d.include?("&lt;script&gt;"))
check("Detay: Markdown işlendi", d.include?("<strong>kolaylaştırmak</strong>") && d.include?("<li>Aynı gün teslimat</li>"))
check("Detay: CreativeWork şeması ve canonical", d.include?('"@type":"CreativeWork"') && d.include?('rel="canonical"'))
pr = body(get("/projelerimiz.html"))
check("Projelerimiz: Çiçekçi filtresi ve detay bağlantısı", pr.include?('data-filter="cicekci"') && pr.include?("projeler/test-cicek-evi"))
check("Site haritasında proje sayfası var", body(get("/sitemap.xml")).include?("/projeler/test-cicek-evi"))
c = page_csrf("/yonetim/icerik/projects/yeni")
r = post("/yonetim/icerik/projects/kaydet", headers: ORIGIN, multipart: [["_csrf", c], ["id", ""], ["title", "Sahte Görsel"], ["category", "kurumsal"], ["summary", "Deneme açıklaması"], ["image__file", "<html><script>x</script></html>" * 3, { filename: "kotu.png", content_type: "image/png" }]])
check("Görsel olmayan dosya (uzantısı .png olsa da) reddediliyor", r.code == "422" && body(r).include?("Yalnızca PNG, JPG veya WebP"))
c = page_csrf("/yonetim/icerik/projects/yeni")
r = post("/yonetim/icerik/projects/kaydet", headers: ORIGIN, form: { "_csrf" => c, "id" => "", "title" => "", "category" => "kurumsal", "summary" => "", "url" => "javascript:alert(1)", "year" => "abc" })
check("Zorunlu alan / geçersiz URL / yıl doğrulaması → 422", r.code == "422" && body(r).include?("Bu alan zorunludur") && body(r).include?("https:// ile başlayan"))

c = page_csrf("/yonetim/icerik/blog/yeni")
r = post("/yonetim/icerik/blog/kaydet", headers: ORIGIN, multipart: [["_csrf", c], ["id", ""], ["published", "1"], ["title", "E-Ticarette Hız Neden Önemli?"], ["slug", ""], ["date", "2026-12-01"],
  ["excerpt", "Sayfa hızının dönüşüm oranına etkisi ve iyileştirme yolları üzerine kısa bir rehber."], ["body", "Giriş paragrafı.\n\n## Ölçüm\n\n[PageSpeed](https://pagespeed.web.dev) ile ölçün."], ["imageAlt", ""], ["seoTitle", ""], ["seoDescription", ""]])
check("Blog yazısı kaydedildi", r.code == "303")
blog = get("/blog.html")
post_page = body(get("/blog/e-ticarette-hiz-neden-onemli.html"))
check("Blog listesi ve yazı sayfası oluşturuldu", blog.code == "200" && post_page.include?('"@type":"BlogPosting"') && post_page.include?('rel="noopener noreferrer"'))
check("Menüye Blog bağlantısı eklendi", body(get("/")).include?('href="blog.html"'))

c = page_csrf("/yonetim/icerik/references/yeni")
post("/yonetim/icerik/references/kaydet", headers: ORIGIN, multipart: [["_csrf", c], ["id", ""], ["published", "1"], ["name", "Test Pet Shop"], ["sector", "Pet Shop"], ["url", "https://ornek-pet.test"]])
check("Referans ana sayfada görünüyor", body(get("/")).include?("Test Pet Shop"))

c = page_csrf("/yonetim/icerik/testimonials/yeni")
post("/yonetim/icerik/testimonials/kaydet", headers: ORIGIN, form: { "_csrf" => c, "id" => "", "published" => "1", "quote" => "İzinsiz yorum metni deneme", "name" => "İzinsiz Kişi", "role" => "", "company" => "" })
check("İzni işaretlenmemiş yorum sitede yayınlanmıyor", !body(get("/")).include?("İzinsiz Kişi"))
c = page_csrf("/yonetim/icerik/testimonials/yeni")
post("/yonetim/icerik/testimonials/kaydet", headers: ORIGIN, form: { "_csrf" => c, "id" => "", "published" => "1", "permission" => "1", "quote" => "İzinli yorum metni deneme", "name" => "İzinli Kişi", "role" => "Kurucu", "company" => "" })
check("İzinli yorum sitede yayınlanıyor", body(get("/")).include?("İzinli Kişi"))

c = page_csrf("/yonetim/ayarlar")
base = JSON.parse(File.read(File.join(TMP, "site.config.json")))
flat = { "brand" => "WebAjans", "companyTitle" => "Test Dijital Ltd. Şti.", "siteUrl" => "https://www.ornek-ajans.test", "contact.phoneDisplay" => "0532 000 00 00",
         "contact.phone" => "+905320000000", "contact.whatsappNumber" => "905320000000", "contact.whatsappMessage" => "Merhaba", "contact.email" => "gecersiz@",
         "contact.address" => "", "contact.city" => "İstanbul", "contact.workingHours" => "", "social.instagram" => "", "social.linkedin" => "", "social.facebook" => "", "social.youtube" => "",
         "seo.ga4MeasurementId" => "G-TEST12345", "seo.googleSiteVerification" => "abcDEF123_-xyz", "form.endpoint" => "/api/teklif", "showPlaceholderSections" => "1" }
r = post("/yonetim/ayarlar", headers: ORIGIN, form: flat.merge("_csrf" => c))
check("Geçersiz e-posta ayarı reddediliyor → 422", r.code == "422" && body(r).include?("Geçerli bir e-posta"))
r = post("/yonetim/ayarlar", headers: ORIGIN, form: flat.merge("_csrf" => c, "contact.email" => "info@ornek-ajans.test"))
home = get("/")
check("Ayarlar kaydedildi ve siteye işlendi", r.code == "303" && body(home).include?("Test Dijital Ltd. Şti.") && body(home).include?('data-wa-number="905320000000"'))
check("GA4: data-ga4 ve CSP'de googletagmanager", body(home).include?('data-ga4="G-TEST12345"') && home["Content-Security-Policy"].to_s.include?("googletagmanager.com"))
check("Search Console doğrulama etiketi", body(home).include?('<meta name="google-site-verification" content="abcDEF123_-xyz">'))
check("Canonical yeni alan adını kullanıyor", body(home).include?('href="https://www.ornek-ajans.test/"'))
check("Ayar dosyası açıklama alanları korunuyor", JSON.parse(File.read(File.join(TMP, "site.config.json")))["_OKUBENI"] == base["_OKUBENI"])

c = page_csrf("/yonetim/seo")
r = post("/yonetim/seo", headers: ORIGIN, form: { "_csrf" => c, "index.html|title" => "Test Başlığı | Web Tasarım Ajansı Deneme", "index.html|description" => "" })
check("Sayfa SEO başlığı değiştirildi", r.code == "303" && body(get("/")).include?("<title>Test Başlığı | Web Tasarım Ajansı Deneme</title>"))

id = JSON.parse(File.read(File.join(TMP, "content", "projects.json"))).find { |p| p["title"].start_with?("Test Çiçek") }["id"]
c = page_csrf("/yonetim/icerik/projects/#{id}")
post("/yonetim/icerik/projects/#{id}/sil", headers: ORIGIN, form: { "_csrf" => c })
check("Proje silindi → sayfası kaldırıldı", get("/projeler/test-cicek-evi-script-alert-1-script.html").code == "404")
check("Silmeden önce yedek alındı", Dir[File.join(DATA, "yedekler", "projects-*.json")].any?)
check("Denetim kaydı tutuluyor", File.read(File.join(DATA, "denetim.log")).include?("GİRİŞ BAŞARILI") && File.read(File.join(DATA, "denetim.log")).include?("SİLİNDİ"))

puts "\n— Parola ve iki adımlı doğrulama"
c = page_csrf("/yonetim/guvenlik")
r = post("/yonetim/guvenlik/sifre", headers: ORIGIN, form: { "_csrf" => c, "mevcut" => "yanlis", "yeni" => "Yeni-Parola-2026!", "tekrar" => "Yeni-Parola-2026!" })
check("Yanlış mevcut parolayla değişiklik reddediliyor", body(r).include?("Mevcut parola hatalı"))
c = page_csrf("/yonetim/guvenlik")
r = post("/yonetim/guvenlik/sifre", headers: ORIGIN, form: { "_csrf" => c, "mevcut" => PASS, "yeni" => "zayif", "tekrar" => "zayif" })
check("Zayıf yeni parola reddediliyor", body(r).include?("En az 12 karakter"))
c = page_csrf("/yonetim/guvenlik")
r = post("/yonetim/guvenlik/2fa-baslat", headers: ORIGIN, form: { "_csrf" => c })
secret = body(r)[%r{<code class="secret">([A-Z2-7 ]+)</code>}, 1].to_s.delete(" ")
c = csrf(body(r))
r = post("/yonetim/guvenlik/2fa-onayla", headers: ORIGIN, form: { "_csrf" => c, "kod" => Security.totp(secret, Time.now.to_i / 30) })
check("2FA etkinleştirildi", r.code == "303" && JSON.parse(File.read(File.join(DATA, "admin.json")))["totp"])
c = page_csrf("/yonetim/")
post("/yonetim/cikis", headers: ORIGIN, form: { "_csrf" => c })
check("Çıkış sonrası panel kapalı", get("/yonetim/").code == "303")
t = csrf(body(get("/yonetim/giris")))
check("2FA açıkken kodsuz giriş → 401", post("/yonetim/giris", headers: ORIGIN, form: { "_csrf" => t, "kullanici" => USER, "parola" => PASS, "kod" => "000000" }).code == "401")
# Etkinleştirmede kullanılan kod tekrar kullanılamaz: bir sonraki 30 sn'lik koda geçilmesini bekle
used_step = JSON.parse(File.read(File.join(DATA, "admin.json")))["totp"]["lastStep"]
sleep 0.5 while Time.now.to_i / 30 <= used_step
code = Security.totp(secret, Time.now.to_i / 30)
r = post("/yonetim/giris", headers: ORIGIN, form: { "_csrf" => t, "kullanici" => USER, "parola" => PASS, "kod" => code })
check("2FA koduyla giriş → 303", r.code == "303")
c = page_csrf("/yonetim/")
post("/yonetim/cikis", headers: ORIGIN, form: { "_csrf" => c })
t = csrf(body(get("/yonetim/giris")))
check("Aynı 2FA kodu ikinci kez kullanılamıyor", post("/yonetim/giris", headers: ORIGIN, form: { "_csrf" => t, "kullanici" => USER, "parola" => PASS, "kod" => code }).code == "401")

puts "\n— Kaba kuvvet koruması"
codes = 6.times.map { post("/yonetim/giris", headers: ORIGIN, form: { "_csrf" => t, "kullanici" => USER, "parola" => "yanlis-#{rand}" }).code }
check("Art arda hatalı denemeler sonrası kilit → 429", codes.last == "429", codes.join(","))
r = post("/yonetim/giris", headers: ORIGIN, form: { "_csrf" => t, "kullanici" => USER, "parola" => PASS, "kod" => Security.totp(secret, Time.now.to_i / 30 + 1) })
check("Kilitliyken doğru parola da kabul edilmiyor", r.code == "429")

puts "\n#{$pass} başarılı, #{$fail.size} başarısız."
unless $fail.empty?
  puts "\nSunucu kaydı (son satırlar):"
  puts File.readlines(log).last(25).join
end
exit($fail.empty? ? 0 : 1)
