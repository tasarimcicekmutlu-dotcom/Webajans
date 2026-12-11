# Yayındaki siteyi dışarıdan kontrol eder. Hiçbir veri kaydetmez (form API'sine yalnızca geçersiz istek gönderir).
#   ruby tools/smoke-remote.rb https://webajans.onrender.com
require "net/http"
require "uri"
require "json"

base = ARGV[0].to_s.sub(%r{/+\z}, "")
abort "Kullanım: ruby tools/smoke-remote.rb https://alanadiniz.com" unless base.start_with?("https://")
admin = ARGV[1] || "/yonetim"
$fail = 0
def check(name, ok, detail = nil)
  puts "#{ok ? '✔' : '✖'} #{name}#{ok || detail.nil? ? '' : " — #{detail}"}"
  $fail += 1 unless ok
end
def fetch(url, method: "GET", body: nil, headers: {})
  u = URI(url)
  r = (method == "POST" ? Net::HTTP::Post : Net::HTTP::Get).new(u)
  headers.each { |k, v| r[k] = v }
  r.body = body if body
  Net::HTTP.start(u.host, u.port, use_ssl: u.scheme == "https", open_timeout: 15, read_timeout: 60) { |h| h.request(r) }
end

r = fetch("#{base}/")
html = r.body.to_s.force_encoding("UTF-8")
check("Ana sayfa 200", r.code == "200", r.code)
check("HSTS", r["Strict-Transport-Security"].to_s.include?("max-age"), r["Strict-Transport-Security"])
check("CSP ve çerçeve koruması", r["Content-Security-Policy"].to_s.include?("frame-ancestors 'none'") && r["X-Frame-Options"] == "DENY")
check("Yer tutucu içerik yok", !html.include?("ph-badge") && !html.include?("[Proje adı]") && !html.include?("[Müşterinizin"))
check("Canonical bu alan adını gösteriyor", html.include?(%(rel="canonical" href="#{base}/")), html[/rel="canonical" href="[^"]+"/])
check("WhatsApp numarası tanımlı", html =~ /data-wa-number="\d{10,15}"/)
http = fetch(base.sub("https://", "http://") + "/iletisim.html")
check("HTTP → HTTPS yönlendirmesi", %w[301 302 307 308].include?(http.code) && http["Location"].to_s.start_with?("https://"), "#{http.code} #{http['Location']}")
check("robots.txt ve sitemap.xml", fetch("#{base}/robots.txt").body.to_s.include?("Sitemap: #{base}/sitemap.xml") && fetch("#{base}/sitemap.xml").code == "200")
check("404 sayfası", fetch("#{base}/olmayan-sayfa-#{rand(1e6)}").code == "404")
check("Gizli dosyalar erişilemez", %w[/data/admin.json /site.config.json /content/projects.json /server/app.rb /.git/config].all? { |p| fetch(base + p).code == "404" })
check("/healthz", fetch("#{base}/healthz").code == "200")
a = fetch("#{base}#{admin}")
check("Panel girişsiz kapalı (giriş sayfasına yönlendirme)", a.code == "303" && a["Location"].to_s.include?("giris"), "#{a.code} #{a['Location']}")
g = fetch("#{base}#{admin}/giris")
check("Giriş sayfası noindex + no-store + Secure çerez", g["X-Robots-Tag"].to_s.include?("noindex") && g["Cache-Control"] == "no-store" && g.get_fields("set-cookie").to_a.join.include?("Secure"))
f = fetch("#{base}/api/teklif", method: "POST", body: "{}", headers: { "Content-Type" => "application/json", "Origin" => base })
check("Teklif API çalışıyor (boş istek → 422, kayıt yok)", f.code == "422", f.code)
puts $fail.zero? ? "\nTüm kontroller başarılı." : "\n#{$fail} kontrol başarısız."
exit($fail.zero? ? 0 : 1)
