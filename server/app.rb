#!/usr/bin/env ruby
# =========================================================
# WebAjans sunucusu — harici bağımlılık yok (Ruby 2.6+ standart kütüphanesi)
#
#   ruby server/app.rb            → http://127.0.0.1:8080
#     /            statik site (dist/)
#     /api/teklif  teklif & iletişim formu (POST, JSON)
#     /yonetim     yönetim paneli (yalnızca site sahibi)
#
# Ortam değişkenleri (hepsi isteğe bağlı):
#   HOST=127.0.0.1  PORT=8080         dinlenecek adres / port (Render'da varsayılan 0.0.0.0 ve $PORT)
#   WEBAJANS_STATE=/var/data          kalıcı disk: içerik, ayarlar, görseller ve data/ burada tutulur (lib/paths.rb)
#   WEBAJANS_HIDE_PLACEHOLDERS=1      yayında yer tutucu proje/yorum/rakamları her koşulda gizle
#   FORCE_HTTPS=1                     HTTP isteklerini HTTPS'e yönlendir, HSTS başlığı gönder (TRUST_PROXY ile)
#   CLIENT_IP_HEADER=CF-Connecting-IP ziyaretçi IP'sinin okunacağı başlık (boşsa X-Forwarded-For)
#   ADMIN_PATH=/yonetim               panel adresi
#   ADMIN_ALLOW_IPS=1.2.3.4,5.6.7.8   panele yalnızca bu IP'ler erişebilir
#   TRUST_PROXY=1                     Nginx/Caddy arkasında: X-Forwarded-For/Proto'ya güven
#   COOKIE_SECURE=1                   çerezleri her zaman Secure işaretle (HTTPS)
#   WEBAJANS_DATA=/yol/data           hassas verilerin klasörü (varsayılan: ./data)
#   SMTP_HOST SMTP_PORT SMTP_USER SMTP_PASS SMTP_FROM NOTIFY_TO   e-posta bildirimi
# =========================================================
require "webrick"
require "json"
require "open3"
require "rbconfig"
require "fileutils"
require "logger"
require "ipaddr"
require_relative "../lib/paths"
require_relative "lib/security"
require_relative "lib/store"
require_relative "lib/quotes"
require_relative "lib/admin"

class App
  HSTS = "max-age=31536000"
  attr_reader :root, :server_dir, :data_dir, :dist, :admin_path, :repo, :inbox, :account, :sessions,
              :login_ip, :login_user, :form_limit, :trust_proxy, :last_build

  def initialize
    @server_dir = __dir__
    @root = File.expand_path("..", __dir__)
    @data_dir = Paths::DATA
    FileUtils.mkdir_p(@data_dir, mode: 0o700)
    @ip_header = Paths.env("CLIENT_IP_HEADER")
    @dist = File.join(@root, "dist")
    @admin_path = "/" + (ENV["ADMIN_PATH"] || "/yonetim").gsub(%r{\A/+|/+\z}, "")
    @trust_proxy = ENV["TRUST_PROXY"] == "1"
    @allow_ips = ENV["ADMIN_ALLOW_IPS"].to_s.split(",").map(&:strip).reject(&:empty?)
    @repo = Store::Repo.new(@root, @data_dir)
    @inbox = Quotes::Inbox.new(File.join(@data_dir, "teklifler.json"))
    @account = Security::Account.new(File.join(@data_dir, "admin.json"))
    @sessions = Security::Sessions.new
    @login_ip = Security::RateLimiter.new(limit: 5, window: 15 * 60)    # IP başına 15 dk'da 5 hatalı deneme
    @login_user = Security::RateLimiter.new(limit: 10, window: 15 * 60) # hesap başına 15 dk'da 10 hatalı deneme
    @form_limit = Security::RateLimiter.new(limit: 5, window: 10 * 60)  # IP başına 10 dk'da 5 form
    @build_mutex = Mutex.new
    @audit_mutex = Mutex.new
    @logger = Logger.new($stderr)
    @logger.formatter = proc { |_, t, _, m| "[#{t.strftime('%H:%M:%S')}] #{m}\n" }
  end

  def log(msg) ; @logger.info(msg); end

  def audit(line)
    @audit_mutex.synchronize do
      File.open(File.join(@data_dir, "denetim.log"), "a", 0o600) { |f| f.puts("#{Time.now.strftime('%Y-%m-%d %H:%M:%S')} #{line}") }
    end
  end

  def audit_tail(n)
    f = File.join(@data_dir, "denetim.log")
    File.exist?(f) ? File.readlines(f).last(n).map(&:chomp) : []
  end

  PRIVATE_NETS = %w[10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 ::1/128 fc00::/7 fe80::/10].map { |n| IPAddr.new(n) }

  def private_ip?(ip)
    a = IPAddr.new(ip)
    PRIVATE_NETS.any? { |n| n.include?(a) }
  rescue IPAddr::Error, ArgumentError
    true
  end

  # Ziyaretçinin IP'si. Vekil sunucu (Render, Nginx) arkasında: CLIENT_IP_HEADER varsa o başlık,
  # yoksa X-Forwarded-For listesinde sağdan ilk özel olmayan adres (sondaki iç vekiller atlanır).
  def client_ip(req)
    peer = req.peeraddr[3].to_s
    return peer unless @trust_proxy
    if @ip_header && (v = req[@ip_header].to_s.strip) != ""
      return v.split(",").first.strip
    end
    hops = req["X-Forwarded-For"].to_s.split(",").map(&:strip).reject(&:empty?)
    return peer if hops.empty?
    hops.reverse.find { |ip| !private_ip?(ip) } || hops.first
  end

  def force_https? ; ENV["FORCE_HTTPS"] == "1"; end

  # FORCE_HTTPS=1 iken vekilden düz HTTP ile gelen GET/HEAD isteklerini HTTPS'e yönlendirir
  def https_redirect(req, res)
    return false unless force_https? && @trust_proxy && req["X-Forwarded-Proto"] == "http"
    if %w[GET HEAD].include?(req.request_method)
      host = req["X-Forwarded-Host"] || req["Host"]
      res.status = 301
      res["Location"] = "https://#{host}#{req.unparsed_uri}"
    else
      res.status = 403
      res.body = "HTTPS gerekli."
    end
    true
  end

  def secure_request?(req)
    ENV["COOKIE_SECURE"] == "1" || req.ssl? || (@trust_proxy && req["X-Forwarded-Proto"] == "https")
  end

  # Sunucu yalnızca bu bilgisayardan erişilebiliyorsa (127.0.0.1) yerel geliştirme modudur
  def local? ; %w[127.0.0.1 localhost ::1].include?(ENV["HOST"] || "127.0.0.1"); end

  def admin_ip_allowed?(ip) ; @allow_ips.empty? || @allow_ips.include?(ip); end

  # Siteyi geçici bir klasöre üretir; hatasızsa dist/ ile yer değiştirir (yayındaki site hiç boş kalmaz).
  def rebuild
    @build_mutex.synchronize do
      tmp = "#{@dist}.yeni"
      FileUtils.rm_rf(tmp)
      out, st = Open3.capture2e({ "WEBAJANS_DIST" => tmp }, RbConfig.ruby, File.join(@root, "build.rb"), chdir: @root)
      ok = st.success?
      if ok
        old = "#{@dist}.eski"
        FileUtils.rm_rf(old)
        File.rename(@dist, old) if File.exist?(@dist)
        File.rename(tmp, @dist)
        FileUtils.rm_rf(old)
      else
        FileUtils.rm_rf(tmp)
        log("BUILD HATASI:\n#{out}")
      end
      @last_build = { ok: ok, at: Time.now, output: out }
      [ok, out]
    end
  end

  # dist/_headers dosyasındaki güvenlik başlıkları (build.rb üretir) yerel sunucuda da uygulanır
  def site_headers
    f = File.join(@dist, "_headers")
    mtime = File.exist?(f) ? File.mtime(f) : nil
    return @site_headers if @site_headers && @site_headers_mtime == mtime
    @site_headers_mtime = mtime
    @site_headers = {}
    return @site_headers unless mtime
    in_root = false
    File.readlines(f).map(&:chomp).each do |l|
      if l =~ %r{\A/\*\s*\z} then in_root = true
      elsif l =~ %r{\A\S} then in_root = false
      elsif in_root && l =~ /\A\s+([\w-]+):\s*(.+)\z/
        k, v = $1, $2.strip
        v = v.sub(/;?\s*upgrade-insecure-requests/, "") unless force_https?
        @site_headers[k] = v
      end
    end
    @site_headers["Strict-Transport-Security"] = HSTS if force_https?
    if ENV["DEV_SELF_FRAMING"] == "1" && local?
      # Yalnızca serve.sh ile yerel geliştirmede: test araçları sayfaları aynı kaynaktan çerçeve içinde açabilsin
      @site_headers["Content-Security-Policy"] = @site_headers["Content-Security-Policy"].to_s.sub("frame-ancestors 'none'", "frame-ancestors 'self'")
      @site_headers["X-Frame-Options"] = "SAMEORIGIN" if @site_headers.key?("X-Frame-Options")
    end
    @site_headers
  end
end

# ---------------------------------------------------------
# Statik site: güvenlik başlıkları, 404 sayfası, önbellek
# ---------------------------------------------------------
class SiteHandler < WEBrick::HTTPServlet::FileHandler
  def initialize(server, app)
    super(server, app.dist, FancyIndexing: false)
    @app = app
  end

  def service(req, res)
    return if @app.https_redirect(req, res)
    unless %w[GET HEAD].include?(req.request_method)
      res.status = 405
      res["Allow"] = "GET, HEAD"
      return
    end
    # Test araçlarının geçici dosyaları (dist/__*.html) dışında site başlıklarını uygula
    unless req.path.start_with?("/__")
      @app.site_headers.each { |k, v| res[k] = v }
    end
    if req.path =~ /\.(css|js|woff2|png|jpe?g|webp|svg|ico)\z/ && req.query_string
      res["Cache-Control"] = "public, max-age=31536000, immutable"
    else
      res["Cache-Control"] = "no-cache"
    end
    super
  rescue WEBrick::HTTPStatus::NotFound
    nf = File.join(@app.dist, "404.html")
    res.status = 404
    res["Content-Type"] = "text/html; charset=utf-8"
    res.body = File.exist?(nf) ? File.read(nf) : "404"
  end
end

# ---------------------------------------------------------
# /api/teklif
# ---------------------------------------------------------
class QuoteServlet < WEBrick::HTTPServlet::AbstractServlet
  def initialize(server, app) ; super(server); @app = app; end

  def json(res, status, h)
    res.status = status
    res["Content-Type"] = "application/json; charset=utf-8"
    res["Cache-Control"] = "no-store"
    res["X-Content-Type-Options"] = "nosniff"
    res.body = JSON.generate(h)
  end

  def service(req, res)
    return if @app.https_redirect(req, res)
    return json(res, 405, error: "Yalnızca POST.") unless req.request_method == "POST"
    return json(res, 411, error: "İstek uzunluğu belirtilmedi.") if req.content_length.nil?
    return json(res, 413, error: "İstek çok büyük.") if req.content_length.to_i > 20_000
    return json(res, 415, error: "JSON bekleniyor.") unless req.content_type.to_s.start_with?("application/json")
    origin = req["Origin"]
    if origin && !origin.empty?
      host = (@app.trust_proxy && req["X-Forwarded-Host"]) || req["Host"]
      return json(res, 403, error: "Kaynak doğrulanamadı.") unless origin.sub(%r{\Ahttps?://}, "").downcase == host.to_s.downcase
    end
    ip = @app.client_ip(req)
    if @app.form_limit.blocked?(ip)
      res["Retry-After"] = @app.form_limit.retry_after(ip).to_s
      return json(res, 429, error: "Çok fazla gönderim.")
    end
    payload = JSON.parse(req.body.to_s.force_encoding("UTF-8").scrub("")) rescue nil
    rec, errors, bot = Quotes.validate(payload)
    if bot
      @app.log("form: bot tuzağı tetiklendi (#{ip}) — kaydedilmedi")
      return json(res, 200, ok: true) # botlara başarılı görünür, hiçbir şey kaydedilmez
    end
    return json(res, 422, ok: false, errors: errors) unless errors.empty?
    @app.form_limit.add(ip)
    item = @app.inbox.add(rec, ip)
    @app.log("form: yeni talep #{item['id']} (#{rec['form']})")
    Quotes.notify(item, @app.repo.config["brand"], method(:log_line))
    json(res, 200, ok: true)
  end

  def log_line(m) ; @app.log(m); end
end

# ---------------------------------------------------------
# /healthz — Render sağlık kontrolü (site oluşturulmuşsa 200)
# ---------------------------------------------------------
class HealthServlet < WEBrick::HTTPServlet::AbstractServlet
  def initialize(server, app) ; super(server); @app = app; end

  def service(_req, res)
    ok = File.exist?(File.join(@app.dist, "index.html"))
    res.status = ok ? 200 : 503
    res["Content-Type"] = "text/plain; charset=utf-8"
    res["Cache-Control"] = "no-store"
    res["X-Robots-Tag"] = "noindex"
    res.body = ok ? "ok" : "site hazır değil"
  end
end

# ---------------------------------------------------------
if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  app = App.new
  # Render gibi platformlar (RENDER=true) dış bağlantıyı 0.0.0.0:$PORT üzerinden bekler
  host = ENV["HOST"] || (ENV["RENDER"] ? "0.0.0.0" : "127.0.0.1")
  port = (ENV["PORT"] || ARGV[0] || 8080).to_i

  if Paths.state?
    # Kalıcı disk: ilk açılışta içerik kopyalanır; site her açılışta diskteki içerikten yeniden oluşturulur
    seeded = Paths.seed!
    puts "  Kalıcı disk: #{Paths::STATE}#{seeded.empty? ? '' : " — hazırlandı: #{seeded.join(', ')}"}"
    ok, out = app.rebuild
    puts out
    abort "Site oluşturulamadı." unless ok
  elsif !File.exist?(File.join(app.dist, "index.html"))
    ok, out = app.rebuild
    puts out
    abort "Site oluşturulamadı." unless ok
  end

  server = WEBrick::HTTPServer.new(
    BindAddress: host, Port: port, ServerSoftware: "WebAjans",
    Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN), AccessLog: [],
    MaxClients: 100, RequestTimeout: 20,
  )
  server.mount("/", SiteHandler, app)
  server.mount("/api/teklif", QuoteServlet, app)
  server.mount(app.admin_path, AdminServlet, app)
  server.mount("/healthz", HealthServlet, app)
  %w[INT TERM].each { |s| trap(s) { server.shutdown } }

  puts "\n  WebAjans sunucusu çalışıyor"
  puts "  Site:            http://#{host}:#{port}/"
  puts "  Yönetim paneli:  http://#{host}:#{port}#{app.admin_path}"
  puts "  Teklif API:      http://#{host}:#{port}/api/teklif"
  puts "  #{app.account.exists? ? 'Yönetici hesabı hazır.' : 'UYARI: yönetici hesabı yok → ruby server/setup-admin.rb'}"
  puts "  Durdurmak için Ctrl+C\n\n"
  server.start
end
