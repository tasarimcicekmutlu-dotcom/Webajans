# Render benzetimi: sunucuyu Render'daki ortam değişkenleriyle (RENDER, PORT, kalıcı disk, vekil başlıkları)
# projenin geçici bir KOPYASINDA çalıştırır; yeniden deploy sonrası verilerin korunduğunu doğrular.
#   ruby tools/test-render.rb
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

TMP   = Dir.mktmpdir("webajans-render")
APP   = File.join(TMP, "app")       # Render'ın her deploy'da sıfırdan kurduğu kod klasörü
STATE = File.join(TMP, "disk")      # kalıcı disk (/var/data)
HOST  = "webajans-test.onrender.com"
SITE  = "https://#{HOST}"
PORT  = free_port
BASE  = "http://127.0.0.1:#{PORT}"
USER  = "sahip_render"
PASS  = "Render-Parolasi-2026!"

def fresh_checkout
  FileUtils.rm_rf(APP)
  FileUtils.mkdir_p(APP)
  %w[build.rb lib src content server site.config.json].each { |f| FileUtils.cp_r(File.join(ROOT, f), APP) }
  FileUtils.rm_rf(File.join(APP, "src", "assets", "img", "uploads"))
end

$log = File.join(TMP, "server.log")
def start_server
  env = { "RENDER" => "true", "PORT" => PORT.to_s, "HOST" => nil, "WEBAJANS_STATE" => STATE, "WEBAJANS_DATA" => nil,
          "WEBAJANS_HIDE_PLACEHOLDERS" => "1", "TRUST_PROXY" => "1", "COOKIE_SECURE" => "1", "FORCE_HTTPS" => "1",
          "RENDER_EXTERNAL_URL" => SITE, "DEV_SELF_FRAMING" => nil, "SMTP_HOST" => nil }
  $pid = spawn(env, RbConfig.ruby, File.join(APP, "server", "app.rb"), chdir: APP, out: [$log, "a"], err: [$log, "a"])
  120.times { break if (TCPSocket.new("127.0.0.1", PORT).close rescue false) != false; sleep 0.25 }
end
def stop_server
  Process.kill("TERM", $pid) rescue nil
  Process.wait($pid) rescue nil
end
at_exit { stop_server; FileUtils.rm_rf(TMP) }

$jar = {}
PROXY = { "Host" => HOST, "X-Forwarded-Proto" => "https", "X-Forwarded-For" => "203.0.113.10, 10.20.30.40" }
def req(method, path, headers: {}, form: nil, multipart: nil, json: nil)
  uri = URI(BASE + path)
  r = { "GET" => Net::HTTP::Get, "POST" => Net::HTTP::Post }[method].new(uri)
  r["Cookie"] = $jar.map { |k, v| "#{k}=#{v}" }.join("; ") unless $jar.empty?
  PROXY.merge(headers).each { |k, v| r[k] = v }
  if form then r.set_form_data(form)
  elsif multipart then r.set_form(multipart.map { |k, v, *o| [k.b, v.to_s.b, *o] }, "multipart/form-data")
  elsif json then r["Content-Type"] = "application/json"; r.body = JSON.generate(json)
  end
  res = Net::HTTP.start(uri.host, uri.port) { |h| h.request(r) }
  Array(res.get_fields("set-cookie")).each { |c| k, v = c.split(";").first.split("=", 2); c =~ /Max-Age=0/ ? $jar.delete(k) : $jar[k] = v }
  res
end
def get(p, **o) ; req("GET", p, **o); end
def post(p, **o) ; req("POST", p, **o); end
def body(res) ; res.body.to_s.force_encoding("UTF-8"); end
def csrf(path) ; body(get(path))[/name="_csrf" value="([^"]+)"/, 1]; end
ORIGIN = { "Origin" => SITE }
def png(w, h)
  raw = (+"").b
  h.times { raw << "\x00".b << ("\xff\x6a\x00".b * w) }
  chunk = ->(t, d) { [d.bytesize].pack("N") + t + d + [Zlib.crc32(t + d)].pack("N") }
  "\x89PNG\r\n\x1A\n".b + chunk["IHDR", [w, h, 8, 2, 0, 0, 0].pack("NNCCCCC")] + chunk["IDAT", Zlib::Deflate.deflate(raw)] + chunk["IEND", ""]
end
VALID = { "ad" => "Ayşe Yılmaz", "telefon" => "0532 123 45 67", "eposta" => "ayse@ornek.test", "hizmet" => "E-Ticaret Sitesi",
          "mesaj" => "Çiçekçi dükkanım için e-ticaret sitesi istiyorum.", "kvkk" => "Evet", "form" => "Yeni Teklif Talebi", "_hp" => "", "_sure" => 9000 }

# =====================================================================
puts "— İlk deploy (boş kalıcı disk)"
fresh_checkout
start_server
log = File.read($log)
check("0.0.0.0 ve Render'ın PORT değeri üzerinde dinliyor", log.include?("http://0.0.0.0:#{PORT}/"), log[-400..])
check("/healthz → 200", get("/healthz").code == "200")
check("Kalıcı disk hazırlandı (içerik, ayarlar, gizli data/ 700)",
      File.exist?(File.join(STATE, "content", "projects.json")) && File.exist?(File.join(STATE, "site.config.json")) &&
      (File.stat(File.join(STATE, "data")).mode & 0o777) == 0o700)
check("Diskteki ayarlarda yer tutucu bölümler kapalı", JSON.parse(File.read(File.join(STATE, "site.config.json")))["showPlaceholderSections"] == false)

home = body(get("/"))
pages = %w[/ /projelerimiz.html /hakkimizda.html /iletisim.html /teklif-al.html].map { |p| body(get(p)) }.join
check("Yayında yer tutucu proje / yorum / rakam yok", !pages.include?("YER TUTUCU") && !pages.include?("ph-badge") && !pages.include?("[Proje adı]") && !pages.include?("[Müşterinizin") && !pages.include?("[Ad Soyad]"),
      pages.scan(/.{60}(?:\[Proje adı\]|\[Müşterinizin|ph-badge).{20}/).first)
check("Projeler sayfası boş durum mesajı gösteriyor", body(get("/projelerimiz.html")).include?("çok yakında"))
check("Footer'da yer tutucu unvan yok (marka adı)", !home.include?("[Ticari unvan") && home.include?("WebAjans. Tüm hakları"), home[/©[^<]{0,80}/])
check("Canonical / sitemap Render adresini kullanıyor", home.include?(%(rel="canonical" href="#{SITE}/")) && body(get("/sitemap.xml")).include?("<loc>#{SITE}/"))
check("Gerçek iletişim bilgileri yerinde", home.include?("tel:+905300630032") && home.include?("mailto:canalkacir1@gmail.com"))

puts "\n— HTTPS ve güvenlik başlıkları"
r = get("/iletisim.html?x=1", headers: { "X-Forwarded-Proto" => "http" })
check("HTTP → HTTPS 301 yönlendirmesi", r.code == "301" && r["Location"] == "#{SITE}/iletisim.html?x=1", "#{r.code} #{r['Location']}")
check("HTTP üzerinden form gönderimi reddediliyor", post("/api/teklif", json: VALID, headers: ORIGIN.merge("X-Forwarded-Proto" => "http")).code == "403")
r = get("/")
check("HSTS başlığı", r["Strict-Transport-Security"].to_s.include?("max-age=31536000"))
check("CSP: upgrade-insecure-requests ve frame-ancestors 'none'", r["Content-Security-Policy"].to_s.include?("upgrade-insecure-requests") && r["Content-Security-Policy"].to_s.include?("frame-ancestors 'none'") && r["X-Frame-Options"] == "DENY")

puts "\n— Teklif formu (vekil arkasında)"
check("Geçerli talep kaydediliyor", post("/api/teklif", json: VALID, headers: ORIGIN).code == "200")
inbox = File.join(STATE, "data", "teklifler.json")
check("Talep kalıcı diskte (data/teklifler.json, 600)", File.exist?(inbox) && File.read(inbox).include?("Ayşe Yılmaz") && (File.stat(inbox).mode & 0o777) == 0o600)
4.times { post("/api/teklif", json: VALID, headers: ORIGIN) }
check("Aynı ziyaretçi 6. gönderimde sınırlanıyor (429)", post("/api/teklif", json: VALID, headers: ORIGIN).code == "429")
r = post("/api/teklif", json: VALID, headers: ORIGIN.merge("X-Forwarded-For" => "198.51.100.77, 10.20.30.40"))
check("Farklı ziyaretçi etkilenmiyor (IP, X-Forwarded-For'dan doğru okunuyor)", r.code == "200", r.code)

puts "\n— Yönetim paneli"
# Render Shell'de: ruby server/setup-admin.rb → hesap kalıcı diske yazılır
paths_data = IO.popen([{ "WEBAJANS_STATE" => STATE, "WEBAJANS_DATA" => nil }, RbConfig.ruby, "-r#{File.join(APP, 'lib', 'paths')}", "-e", "print Paths::DATA"], &:read)
check("setup-admin.rb hesabı kalıcı diske yazar", paths_data == File.join(STATE, "data"), paths_data)
Security::Account.new(File.join(STATE, "data", "admin.json")).create(USER, PASS)
t = csrf("/yonetim/giris")
r = post("/yonetim/giris", form: { "_csrf" => t, "kullanici" => USER, "parola" => PASS }, headers: ORIGIN)
sc = r.get_fields("set-cookie").to_a.join
check("HTTPS üzerinden giriş → 303, çerez Secure + HttpOnly + SameSite=Strict", r.code == "303" && sc.include?("Secure") && sc.include?("HttpOnly") && sc.include?("SameSite=Strict"), "#{r.code} #{sc}")
check("Panel yanıtlarında HSTS", get("/yonetim/")["Strict-Transport-Security"].to_s.include?("max-age"))
check("Güvenlik sayfası algılanan IP'yi gösteriyor", body(get("/yonetim/guvenlik")).include?("203.0.113.10"))
check("Başka siteden panel işlemi → 403", post("/yonetim/yayinla", form: { "_csrf" => csrf("/yonetim/") }, headers: { "Origin" => "https://kotu-site.test" }).code == "403")

c = csrf("/yonetim/icerik/projects/yeni")
r = post("/yonetim/icerik/projects/kaydet", headers: ORIGIN, multipart: [
  ["_csrf", c], ["id", ""], ["published", "1"], ["featured", "1"], ["title", "Kalıcı Çiçek Evi"], ["slug", ""], ["client", "Deneme"],
  ["category", "cicekci"], ["tags", "E-Ticaret"], ["summary", "Kalıcılık testi için proje."], ["description", "Açıklama."],
  ["technologies", "WordPress"], ["image__file", png(80, 50), { filename: "e.png", content_type: "image/png" }], ["imageAlt", ""],
  ["url", "https://ornek.test"], ["result", ""], ["year", "2026"], ["theme", "orange"], ["seoTitle", ""], ["seoDescription", ""],
])
check("Panelden görselli proje kaydedildi", r.code == "303", r.code)
img = body(get("/projeler/kalici-cicek-evi.html"))[%r{/assets/img/uploads/projects-[\w-]+\.png}]
check("Görsel ve içerik kalıcı diske yazıldı", img && File.exist?(File.join(STATE, "uploads", File.basename(img))) &&
      File.read(File.join(STATE, "content", "projects.json")).include?("Kalıcı Çiçek Evi") && !File.exist?(File.join(APP, "content", "x")))
check("Depodaki içerik dosyası değişmedi", !File.read(File.join(APP, "content", "projects.json")).include?("Kalıcı Çiçek Evi"))
check("Yer tutucular gizliyken gerçek proje yayında", body(get("/projelerimiz.html")).include?("Kalıcı Çiçek Evi") && get(img).code == "200")
cfg_form = body(get("/yonetim/ayarlar"))
fields = cfg_form.scan(/name="([\w.]+)"[^>]*value="([^"]*)"/).to_h
c = cfg_form[/name="_csrf" value="([^"]+)"/, 1]
r = post("/yonetim/ayarlar", headers: ORIGIN, form: fields.merge("_csrf" => c, "contact.workingHours" => "Hafta içi 09:00 – 18:00"))
check("Ayarlar panelden kaydedildi (kalıcı disk)", r.code == "303" && File.read(File.join(STATE, "site.config.json")).include?("09:00"), r.code)

puts "\n— Yeni deploy (kod klasörü sıfırdan, disk aynı)"
stop_server
fresh_checkout
start_server
check("Sunucu yeniden açıldı", get("/healthz").code == "200")
check("Panelden eklenen proje ve görseli duruyor", body(get("/projelerimiz.html")).include?("Kalıcı Çiçek Evi") && get(img).code == "200")
check("Ayar değişikliği duruyor", body(get("/iletisim.html")).include?("09:00"))
check("Teklif talepleri duruyor", File.read(inbox).include?("Ayşe Yılmaz"))
$jar.clear
t = csrf("/yonetim/giris")
r = post("/yonetim/giris", form: { "_csrf" => t, "kullanici" => USER, "parola" => PASS }, headers: ORIGIN)
check("Yönetici hesabı duruyor, giriş çalışıyor", r.code == "303", r.code)
check("Talepler panelde listeleniyor", body(get("/yonetim/teklifler")).include?("Ayşe Yılmaz"))

puts "\n#{$pass} başarılı, #{$fail.size} başarısız."
unless $fail.empty?
  puts "Sunucu kaydı (son satırlar):", File.read($log).lines.last(25).join
  exit 1
end
