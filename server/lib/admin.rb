# Yönetim paneli (yalnızca site sahibi) — sunucu tarafında üretilen HTML, harici bağımlılık yok.
require "webrick"
require "cgi"
require "uri"
require_relative "security"
require_relative "store"

class AdminServlet < WEBrick::HTTPServlet::AbstractServlet
  COOKIE = "wa_admin"
  PRE_COOKIE = "wa_pre"
  MAX_BODY = 6 * 1024 * 1024

  def initialize(server, app)
    super(server)
    @app = app
  end

  def h(s) ; CGI.escapeHTML(s.to_s); end
  def base ; @app.admin_path; end
  def url(p = "") ; "#{base}#{p}"; end

  # ------------------------------------------------------------------
  # İstek işleme
  # ------------------------------------------------------------------
  def service(req, res)
    @req = req
    return if @app.https_redirect(req, res)
    headers(res)
    ip = @app.client_ip(req)
    unless @app.admin_ip_allowed?(ip)
      return deny(res, 403, "Bu IP adresinden yönetim paneline erişim izni yok.")
    end
    return deny(res, 405, "İzin verilmeyen istek.") unless %w[GET POST].include?(req.request_method)
    return deny(res, 411, "İstek uzunluğu belirtilmedi.") if req.request_method == "POST" && req.content_length.nil?
    if req.request_method == "POST" && req.content_length.to_i > MAX_BODY
      return deny(res, 413, "Gönderilen veri çok büyük.")
    end
    path = req.path.sub(%r{\A#{Regexp.escape(base)}}, "")
    path = "/" if path.empty?

    return asset(res, path) if path.start_with?("/assets/")
    return login(req, res, ip) if path == "/giris"

    @token = cookie(req, COOKIE)
    @sess = @app.sessions.get(@token)
    unless @sess
      return deny(res, 403, "Oturum süresi doldu. Lütfen yeniden giriş yapın.") if req.request_method == "POST"
      return redirect(res, url("/giris"))
    end

    if req.request_method == "POST"
      return deny(res, 403, "Güvenlik doğrulaması başarısız (CSRF). Sayfayı yenileyip tekrar deneyin.") unless same_origin?(req) && Security.secure_compare(param(req, "_csrf"), @sess[:csrf])
    end
    @req = req
    route(req, res, path, ip)
  rescue WEBrick::HTTPStatus::Status
    raise
  rescue StandardError => e
    @app.log("PANEL HATASI #{e.class}: #{e.message}\n  #{e.backtrace.first(5).join("\n  ")}")
    deny(res, 500, "Beklenmeyen bir hata oluştu. Ayrıntılar sunucu kaydına yazıldı.")
  end

  def route(req, res, path, ip)
    get = req.request_method == "GET"
    post = req.request_method == "POST"
    case path
    when "/"                         then get ? dashboard(res) : nf(res)
    when "/cikis"                    then post ? logout(res, ip) : nf(res)
    when "/yayinla"                  then post ? publish(res, ip) : nf(res)
    when "/teklifler"                then get ? quotes(res) : nf(res)
    when %r{\A/teklifler/(\w+)\z}    then get ? quote(res, $1) : nf(res)
    when %r{\A/teklifler/(\w+)/(okundu|okunmadi|sil)\z} then post ? quote_action(res, $1, $2, ip) : nf(res)
    when "/ayarlar"                  then get ? settings(res) : save_settings(req, res, ip)
    when "/seo"                      then get ? seo(res) : save_seo(req, res, ip)
    when "/guvenlik"                 then get ? security(res) : nf(res)
    when "/guvenlik/sifre"           then post ? change_password(req, res, ip) : nf(res)
    when "/guvenlik/oturumlar"       then post ? logout_all(res, ip) : nf(res)
    when "/guvenlik/2fa-baslat"      then post ? totp_start(res) : nf(res)
    when "/guvenlik/2fa-onayla"      then post ? totp_confirm(req, res, ip) : nf(res)
    when "/guvenlik/2fa-kapat"       then post ? totp_disable(req, res, ip) : nf(res)
    when %r{\A/icerik/(\w+)\z}       then get && col($1) ? collection(res, $1) : nf(res)
    when %r{\A/icerik/(\w+)/yeni\z}  then get && col($1) ? edit_form(res, $1, nil) : nf(res)
    when %r{\A/icerik/(\w+)/kaydet\z} then post && col($1) ? save_item(req, res, $1, ip) : nf(res)
    when %r{\A/icerik/(\w+)/(\w+)\z} then get && col($1) ? edit_form(res, $1, $2) : nf(res)
    when %r{\A/icerik/(\w+)/(\w+)/(sil|yukari|asagi)\z} then post && col($1) ? item_action(res, $1, $2, $3, ip) : nf(res)
    else nf(res)
    end
  end

  def col(name) ; Store::COLLECTIONS[name]; end

  # ------------------------------------------------------------------
  # Yardımcılar
  # ------------------------------------------------------------------
  def headers(res)
    res["Content-Security-Policy"] = "default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self' data:; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
    res["X-Frame-Options"] = "DENY"
    res["X-Content-Type-Options"] = "nosniff"
    res["Referrer-Policy"] = "no-referrer"
    res["Cache-Control"] = "no-store"
    res["X-Robots-Tag"] = "noindex, nofollow"
    res["Cross-Origin-Opener-Policy"] = "same-origin"
    res["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()"
    res["Strict-Transport-Security"] = App::HSTS if @app.force_https?
  end

  def ip_diag
    rows = [["Algılanan IP adresiniz", @app.client_ip(@req)], ["Bağlantı", @app.secure_request?(@req) ? "HTTPS" : "HTTP"]]
    %w[X-Forwarded-For X-Forwarded-Proto CF-Connecting-IP True-Client-IP X-Real-IP].each { |k| rows << [k, @req[k]] if @req[k] }
    %(<table class="table kv"><tbody>) + rows.map { |k, v| "<tr><th>#{h k}</th><td><code>#{h v}</code></td></tr>" }.join + "</tbody></table>"
  end

  def cookie(req, name)
    c = req.cookies.find { |x| x.name == name }
    c && c.value
  end

  def set_cookie(res, req, name, value, max_age: nil, path: base)
    attrs = ["#{name}=#{value}", "Path=#{path}", "HttpOnly", "SameSite=Strict"]
    attrs << "Secure" if @app.secure_request?(req)
    attrs << "Max-Age=#{max_age}" if max_age
    res.cookies << attrs.join("; ") # WEBrick ham çerez dizgesini olduğu gibi gönderir
  end

  def same_origin?(req)
    origin = req["Origin"] || (req["Referer"] && req["Referer"][%r{\Ahttps?://[^/]+}])
    return true if origin.nil? || origin.empty?
    host = req["X-Forwarded-Host"] && @app.trust_proxy ? req["X-Forwarded-Host"] : req["Host"]
    URI(origin).host.to_s.downcase == host.to_s.split(":").first.to_s.downcase &&
      (URI(origin).port.to_s == (host.to_s[/:(\d+)\z/, 1] || URI(origin).default_port.to_s))
  rescue URI::Error
    false
  end

  def params(req)
    @params ||= {}
    @params[req.object_id] ||= begin
      q = req.query
      q.each_with_object({}) do |(k, v), out|
        if v.respond_to?(:filename) && v.filename
          out[k] = { filename: v.filename.to_s, data: v.to_s.b } unless v.to_s.empty?
        else
          out[k] = v.to_s.dup.force_encoding("UTF-8").scrub("")
        end
      end
    end
  end

  def param(req, k) ; v = params(req)[k]; v.is_a?(String) ? v : ""; end

  def redirect(res, to)
    res.status = 303
    res["Location"] = to
    res.body = ""
  end

  def flash(type, msg) ; @sess[:flash] = [type, msg]; end

  def deny(res, status, msg)
    res.status = status
    res["Content-Type"] = "text/html; charset=utf-8"
    res.body = page("Hata", %(<div class="card narrow"><h1>#{status == 403 ? 'Erişim engellendi' : 'Hata'}</h1><p>#{h msg}</p><p><a class="btn" href="#{url('/')}">Panele dön</a></p></div>), nav: false)
  end

  def nf(res) ; deny(res, 404, "Sayfa bulunamadı."); end

  def asset(res, path)
    file = { "/assets/admin.css" => "admin.css", "/assets/admin.js" => "admin.js" }[path]
    return nf(res) unless file
    res["Content-Type"] = file.end_with?(".css") ? "text/css; charset=utf-8" : "text/javascript; charset=utf-8"
    res["Cache-Control"] = "no-cache"
    res.body = File.read(File.join(@app.server_dir, "public", file))
  end

  def html(res, title, body, status: 200)
    res.status = status
    res["Content-Type"] = "text/html; charset=utf-8"
    res.body = page(title, body)
  end

  def csrf_field ; %(<input type="hidden" name="_csrf" value="#{h @sess[:csrf]}">); end

  def post_button(action, label, cls: "btn", confirm: nil)
    c = confirm ? %( data-confirm="#{h confirm}") : ""
    %(<form method="post" action="#{h action}" class="inline"#{c}>#{csrf_field}<button type="submit" class="#{cls}">#{label}</button></form>)
  end

  NAV = [
    ["/", "Genel Bakış"], ["/teklifler", "Teklif Talepleri"], ["/icerik/projects", "Projeler"], ["/icerik/references", "Referanslar"],
    ["/icerik/testimonials", "Müşteri Yorumları"], ["/icerik/blog", "Blog"], ["/icerik/services", "Hizmet Kartları"],
    ["/icerik/stats", "Rakamlar"], ["/seo", "Sayfa SEO"], ["/ayarlar", "Firma Bilgileri"], ["/guvenlik", "Güvenlik"],
  ].freeze

  def page(title, body, nav: true)
    flash_html = ""
    if nav && @sess && (f = @sess[:flash])
      @sess[:flash] = nil
      flash_html = %(<div class="flash #{h f[0]}" role="status">#{f[1]}</div>)
    end
    current = @req ? @req.path.sub(base, "") : ""
    current = "/" if current.empty?
    sidebar = if nav && @sess
      unread = @app.inbox.unread
      links = NAV.map do |p, l|
        active = p == "/" ? current == "/" : current.start_with?(p)
        badge = p == "/teklifler" && unread > 0 ? %(<span class="pill">#{unread}</span>) : ""
        %(<a href="#{url(p)}"#{active ? ' class="active" aria-current="page"' : ''}>#{h l}#{badge}</a>)
      end.join
      <<~HTML
        <aside class="side">
          <a class="brand" href="#{url('/')}"><span class="mark">W</span> Yönetim</a>
          <nav aria-label="Panel menüsü">#{links}</nav>
          <div class="side-foot">
            <a href="/" target="_blank" rel="noopener">Siteyi görüntüle ↗</a>
            #{post_button(url('/cikis'), 'Çıkış yap', cls: 'link')}
            <small>#{h @sess[:user]}</small>
          </div>
        </aside>
      HTML
    else
      ""
    end
    <<~HTML
      <!DOCTYPE html>
      <html lang="tr"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width, initial-scale=1">
      <meta name="robots" content="noindex, nofollow"><title>#{h title} · Yönetim Paneli</title>
      <link rel="stylesheet" href="#{url('/assets/admin.css')}"><script src="#{url('/assets/admin.js')}" defer></script></head>
      <body class="#{nav && @sess ? 'has-side' : 'bare'}">
      #{sidebar}
      <main class="main">#{flash_html}#{body}</main>
      </body></html>
    HTML
  end

  def audit(ip, action) ; @app.audit("#{ip} #{@sess ? @sess[:user] : '-'} #{action}"); end

  def build_and_flash(prefix)
    ok, out = @app.rebuild
    if ok
      flash("ok", "#{h prefix} Site yeniden oluşturuldu.")
    else
      errs = out.lines.select { |l| l =~ /^\s+- / || l.include?("✖") }.first(8).map { |l| h l.strip }.join("<br>")
      flash("err", "#{h prefix} Ancak site oluşturulurken hata çıktı; yayındaki site değişmedi:<br>#{errs}")
    end
  end

  # ------------------------------------------------------------------
  # Giriş / çıkış
  # ------------------------------------------------------------------
  def login(req, res, ip)
    unless @app.account.exists?
      return html(res, "Kurulum gerekli", <<~HTML, status: 503)
        <div class="card narrow"><h1>Yönetici hesabı henüz oluşturulmadı</h1>
        <p>Güvenlik nedeniyle ilk hesap tarayıcıdan değil, bilgisayarınızdaki terminalden oluşturulur:</p>
        <pre>ruby server/setup-admin.rb</pre><p>Ardından bu sayfayı yenileyin.</p></div>
      HTML
    end
    pre = cookie(req, PRE_COOKIE)
    if req.request_method == "GET"
      if @app.sessions.get(cookie(req, COOKIE))
        return redirect(res, url("/"))
      end
      pre = SecureRandom.urlsafe_base64(24)
      set_cookie(res, req, PRE_COOKIE, pre, max_age: 1800, path: "#{base}/giris")
      return html(res, "Giriş", login_form(pre, nil))
    end
    return deny(res, 405, "İzin verilmeyen istek.") unless req.request_method == "POST"

    ok_csrf = same_origin?(req) && pre && Security.secure_compare(param(req, "_csrf"), pre)
    return deny(res, 403, "Güvenlik doğrulaması başarısız. Giriş sayfasını yenileyip tekrar deneyin.") unless ok_csrf

    user = param(req, "kullanici").strip[0, 64]
    if @app.login_ip.blocked?(ip) || @app.login_user.blocked?("acct")
      wait = [@app.login_ip.retry_after(ip), @app.login_user.retry_after("acct")].max
      @app.audit("#{ip} #{user} GİRİŞ ENGELLENDİ (çok fazla deneme)")
      return html(res, "Giriş", login_form(pre, "Çok fazla hatalı deneme. Lütfen #{(wait / 60.0).ceil} dakika sonra tekrar deneyin."), status: 429)
    end

    acct = @app.account.data
    user_ok = Security.secure_compare(user.downcase, acct["username"].to_s.downcase)
    pass_ok = Security.verify_password(param(req, "parola"), user_ok ? acct["password"] : Security::DUMMY)
    totp_ok = true
    if user_ok && pass_ok && acct["totp"]
      step = Security.verify_totp(acct["totp"]["secret"], param(req, "kod"), last_step: acct["totp"]["lastStep"].to_i)
      totp_ok = !step.nil?
      @app.account.update { |d| d["totp"]["lastStep"] = step } if step
    end

    unless user_ok && pass_ok && totp_ok
      @app.login_ip.add(ip)
      @app.login_user.add("acct")
      @app.audit("#{ip} #{user} GİRİŞ BAŞARISIZ")
      sleep 0.4
      return html(res, "Giriş", login_form(pre, "Kullanıcı adı, parola veya doğrulama kodu hatalı."), status: 401)
    end

    @app.login_ip.reset(ip)
    @app.login_user.reset("acct")
    token = @app.sessions.create(acct["username"], ip, req["User-Agent"])
    set_cookie(res, req, COOKIE, token)
    set_cookie(res, req, PRE_COOKIE, "", max_age: 0, path: "#{base}/giris")
    @app.audit("#{ip} #{acct['username']} GİRİŞ BAŞARILI")
    redirect(res, url("/"))
  end

  def login_form(pre, error)
    totp = @app.account.data && @app.account.data["totp"]
    <<~HTML
      <form class="card narrow login" method="post" action="#{url('/giris')}" autocomplete="on">
        <div class="brand big"><span class="mark">W</span> Yönetim Paneli</div>
        #{error ? %(<div class="flash err" role="alert">#{h error}</div>) : ''}
        <input type="hidden" name="_csrf" value="#{h pre}">
        <label>Kullanıcı adı<input name="kullanici" autocomplete="username" required maxlength="64" autofocus></label>
        <label>Parola<input type="password" name="parola" autocomplete="current-password" required maxlength="256"></label>
        #{totp ? '<label>Doğrulama kodu (Authenticator)<input name="kod" inputmode="numeric" autocomplete="one-time-code" pattern="[0-9 ]{6,7}" required maxlength="7"></label>' : ''}
        <button class="btn primary" type="submit">Giriş yap</button>
        <p class="muted small">Bu alan yalnızca site yöneticisi içindir. Tüm giriş denemeleri kayıt altına alınır.</p>
      </form>
    HTML
  end

  def logout(res, ip)
    audit(ip, "ÇIKIŞ")
    @app.sessions.destroy(@token)
    set_cookie(res, @req, COOKIE, "", max_age: 0)
    redirect(res, url("/giris"))
  end

  def logout_all(res, ip)
    audit(ip, "TÜM OTURUMLAR KAPATILDI")
    @app.sessions.destroy_all
    set_cookie(res, @req, COOKIE, "", max_age: 0)
    redirect(res, url("/giris"))
  end

  # ------------------------------------------------------------------
  # Genel bakış
  # ------------------------------------------------------------------
  def dashboard(res)
    repo = @app.repo
    cfg = repo.config
    missing = Store.missing_info(repo)
    counts = Store::COLLECTIONS.map do |name, c|
      items = repo.list(name)
      pub = items.count { |i| i["published"] != false }
      %(<a class="stat" href="#{url("/icerik/#{name}")}"><strong>#{pub}</strong><span>#{h c[:title]}</span>#{items.size != pub ? %(<small>#{items.size - pub} taslak</small>) : ''}</a>)
    end.join
    unread = @app.inbox.unread
    ga = cfg.dig("seo", "ga4MeasurementId").to_s
    gsc = cfg.dig("seo", "googleSiteVerification").to_s
    miss_html = if missing.empty?
      %(<p class="ok-text">✔ Yer tutucu veya eksik bilgi kalmadı. Yayın build'i için: <code>ruby build.rb --strict</code></p>)
    else
      rows = missing.map { |g, l, s| "<tr><td>#{h g}</td><td>#{h l}</td><td><span class=\"tag warn\">#{h s}</span></td></tr>" }.join
      %(<table class="table"><thead><tr><th>Bölüm</th><th>Alan</th><th>Durum</th></tr></thead><tbody>#{rows}</tbody></table>
        <p class="muted small">Firma bilgilerini <a href="#{url('/ayarlar')}">Firma Bilgileri</a> sayfasından, yer tutucu kayıtları ilgili içerik bölümünden düzenleyin ya da silin.</p>)
    end
    last = @app.last_build
    build_html = last ? %(<p class="#{last[:ok] ? 'ok-text' : 'err-text'}">#{last[:ok] ? '✔' : '✖'} Son oluşturma: #{h last[:at].strftime('%d.%m.%Y %H:%M:%S')}</p>) : %(<p class="muted">Bu oturumda henüz site oluşturulmadı.</p>)
    html(res, "Genel Bakış", <<~HTML)
      <header class="head"><div><h1>Genel Bakış</h1><p class="muted">#{h cfg['brand']} · #{h cfg['siteUrl']}</p></div>
        #{post_button(url('/yayinla'), 'Siteyi yeniden oluştur', cls: 'btn primary')}</header>
      <div class="stats">
        <a class="stat accent" href="#{url('/teklifler')}"><strong>#{unread}</strong><span>Okunmamış teklif talebi</span></a>
        #{counts}
      </div>
      <section class="card"><h2>Yayın öncesi eksik bilgiler</h2>#{miss_html}</section>
      <div class="cols">
        <section class="card"><h2>Google entegrasyonları</h2>
          <ul class="checks">
            <li class="#{ga.empty? ? 'no' : 'yes'}">Google Analytics 4: #{ga.empty? ? 'tanımlı değil' : h(ga) + ' (çerez onayıyla yüklenir)'}</li>
            <li class="#{gsc.empty? ? 'no' : 'yes'}">Search Console doğrulaması: #{gsc.empty? ? 'tanımlı değil' : 'meta etiketi ekleniyor'}</li>
            <li class="yes">Site haritası: <code>#{h cfg['siteUrl']}/sitemap.xml</code></li>
          </ul>
          <p class="muted small">Kimlikleri <a href="#{url('/ayarlar')}">Firma Bilgileri → Google ve form</a> bölümünden girin.</p>
        </section>
        <section class="card"><h2>Site</h2>#{build_html}
          <p class="muted small">İçerik kaydettiğinizde site otomatik olarak yeniden oluşturulur. Yayındaki sunucuya yüklenecek dosyalar <code>dist/</code> klasöründedir.</p>
        </section>
      </div>
    HTML
  end

  def publish(res, ip)
    audit(ip, "SİTE YENİDEN OLUŞTURULDU")
    build_and_flash("")
    redirect(res, url("/"))
  end

  # ------------------------------------------------------------------
  # Teklif talepleri
  # ------------------------------------------------------------------
  def quotes(res)
    list = @app.inbox.all
    rows = list.map do |q|
      %(<tr class="#{q['read'] ? '' : 'unread'}"><td><a href="#{url("/teklifler/#{h q['id']}")}">#{h q['ad']}</a></td><td>#{h q['form']}</td><td>#{h q['hizmet']}</td><td>#{h Time.parse(q['received']).strftime('%d.%m.%Y %H:%M') rescue ''}</td></tr>)
    end.join
    body = list.empty? ? %(<p class="muted">Henüz talep yok. Sitedeki teklif ve iletişim formlarından gelen talepler burada listelenir.</p>) :
      %(<table class="table"><thead><tr><th>Ad Soyad</th><th>Form</th><th>Hizmet</th><th>Tarih</th></tr></thead><tbody>#{rows}</tbody></table>)
    mail = ENV["SMTP_HOST"].to_s.empty? ? %(<p class="muted small">E-posta bildirimi kapalı. Açmak için README → “Teklif formu ve e-posta bildirimi” bölümüne bakın.</p>) : ""
    html(res, "Teklif Talepleri", %(<header class="head"><h1>Teklif Talepleri</h1></header><section class="card">#{body}#{mail}</section>))
  end

  def quote(res, id)
    q = @app.inbox.find(id) or return nf(res)
    @app.inbox.mark(id, true) unless q["read"]
    rows = Quotes::FIELDS.map { |k, f| q[k].to_s.empty? ? nil : %(<tr><th>#{h f[:label]}</th><td>#{h(q[k]).gsub("\n", '<br>')}</td></tr>) }.compact.join
    tel = q["telefon"].to_s.gsub(/[^\d+]/, "")
    html(res, "Talep", <<~HTML)
      <header class="head"><div><h1>#{h q['ad']}</h1><p class="muted">#{h Time.parse(q['received']).strftime('%d.%m.%Y %H:%M')} · IP #{h q['ip']}</p></div>
        <div class="actions"><a class="btn" href="mailto:#{h q['eposta']}">E-posta gönder</a><a class="btn" href="tel:#{h tel}">Ara</a>
        #{post_button(url("/teklifler/#{h id}/okunmadi"), 'Okunmadı yap')}
        #{post_button(url("/teklifler/#{h id}/sil"), 'Sil', cls: 'btn danger', confirm: 'Bu talep kalıcı olarak silinsin mi?')}</div></header>
      <section class="card"><table class="table kv">#{rows}</table></section>
      <p><a href="#{url('/teklifler')}">← Tüm talepler</a></p>
    HTML
  end

  def quote_action(res, id, act, ip)
    case act
    when "okundu" then @app.inbox.mark(id, true)
    when "okunmadi" then @app.inbox.mark(id, false)
    when "sil" then @app.inbox.delete(id); audit(ip, "TALEP SİLİNDİ #{id}"); flash("ok", "Talep silindi.")
    end
    redirect(res, url("/teklifler"))
  end

  # ------------------------------------------------------------------
  # İçerik koleksiyonları
  # ------------------------------------------------------------------
  def collection(res, name)
    c = col(name)
    items = @app.repo.list(name)
    rows = items.each_with_index.map do |it, i|
      ph = Store.item_ph?(it)
      cells = c[:list].map.with_index do |k, ci|
        v = it[k]
        v = Catalog::CATEGORIES[v] || v if k == "category"
        txt = h(v.is_a?(Array) ? v.join(", ") : v)
        ci.zero? ? %(<td><a href="#{url("/icerik/#{name}/#{h it['id']}")}">#{txt.empty? ? '(adsız)' : txt}</a></td>) : "<td>#{txt}</td>"
      end.join
      status = [it["published"] == false ? %(<span class="tag">Taslak</span>) : %(<span class="tag ok">Yayında</span>),
                ph ? %(<span class="tag warn">Yer tutucu</span>) : nil,
                name == "testimonials" && !ph && !it["permission"] ? %(<span class="tag warn">İzin yok</span>) : nil].compact.join(" ")
      move = [i > 0 ? post_button(url("/icerik/#{name}/#{h it['id']}/yukari"), "↑", cls: "icon-btn") : "",
              i < items.size - 1 ? post_button(url("/icerik/#{name}/#{h it['id']}/asagi"), "↓", cls: "icon-btn") : ""].join
      %(<tr>#{cells}<td>#{status}</td><td class="nowrap">#{move}</td></tr>)
    end.join
    heads = c[:list].map { |k| "<th>#{h c[:fields].find { |f| f[:key] == k }[:label]}</th>" }.join
    table = items.empty? ? %(<p class="muted">Henüz kayıt yok.</p>) :
      %(<table class="table"><thead><tr>#{heads}<th>Durum</th><th>Sıra</th></tr></thead><tbody>#{rows}</tbody></table>)
    html(res, c[:title], <<~HTML)
      <header class="head"><div><h1>#{h c[:title]}</h1><p class="muted">#{h c[:intro]}</p></div>
        <a class="btn primary" href="#{url("/icerik/#{name}/yeni")}">+ Yeni #{h c[:singular].downcase}</a></header>
      <section class="card">#{table}</section>
    HTML
  end

  def field_html(f, item, errors)
    k = f[:key]
    v = item.key?(k) ? item[k] : f[:default]
    err = errors[k]
    id = "f-#{k.tr('.', '-')}"
    hint = f[:hint] ? %(<small class="hint">#{h f[:hint]}</small>) : ""
    ph = Store.ph?(v) ? %( <span class="tag warn">yer tutucu</span>) : ""
    req = f[:required] ? %( <span class="req" aria-hidden="true">*</span>) : ""
    max = f[:max] ? %( maxlength="#{f[:max]}") : ""
    errh = err ? %(<small class="error-msg" id="#{id}-err">#{h err}</small>) : ""
    aria = err ? %( aria-invalid="true" aria-describedby="#{id}-err") : ""
    control = case f[:type]
      when :bool
        return %(<div class="field check#{err ? ' has-error' : ''}"><label><input type="checkbox" name="#{h k}" value="1"#{v ? ' checked' : ''}> #{h f[:label]}</label>#{hint}#{errh}</div>)
      when :textarea, :markdown
        %(<textarea id="#{id}" name="#{h k}" rows="#{f[:rows] || 4}"#{max}#{aria}#{f[:type] == :markdown ? ' class="mono"' : ''}>#{h v}</textarea>)
      when :select
        opts = f[:options].map { |ok, ol| %(<option value="#{h ok}"#{ok == v ? ' selected' : ''}>#{h ol}</option>) }.join
        %(<select id="#{id}" name="#{h k}"#{aria}>#{f[:required] ? '' : '<option value="">—</option>'}#{opts}</select>)
      when :list
        %(<input id="#{id}" name="#{h k}" value="#{h Array(v).join(', ')}"#{aria}>)
      when :date
        %(<input id="#{id}" type="date" name="#{h k}" value="#{h(v.to_s.empty? ? Date.today.iso8601 : v)}"#{aria}>)
      when :image
        prev = v.to_s.empty? ? %(<span class="muted small">Görsel yok</span>) :
          %(<img class="thumb" src="/#{h v}" alt=""><label class="small"><input type="checkbox" name="#{h k}__remove" value="1"> Görseli kaldır</label>)
        %(<div class="img-field">#{prev}<input id="#{id}" type="file" name="#{h k}__file" accept="image/png,image/jpeg,image/webp"#{aria}></div>)
      when :url
        %(<input id="#{id}" type="url" name="#{h k}" value="#{h v}" placeholder="https://"#{max}#{aria}>)
      when :email
        %(<input id="#{id}" type="email" name="#{h k}" value="#{h v}"#{max}#{aria}>)
      else
        %(<input id="#{id}" name="#{h k}" value="#{h v}"#{max}#{aria}>)
      end
    counter = f[:max] && %i[text textarea markdown].include?(f[:type]) ? %( data-count="#{f[:max]}") : ""
    %(<div class="field#{err ? ' has-error' : ''}"#{counter}><label for="#{id}">#{h f[:label]}#{req}#{ph}</label>#{control}#{hint}#{errh}</div>)
  end

  def edit_form(res, name, id, item: nil, errors: {}, status: 200)
    c = col(name)
    item ||= id ? @app.repo.find(name, id) : {}
    return nf(res) unless item
    multipart = c[:fields].any? { |f| f[:type] == :image }
    fields = c[:fields].map { |f| field_html(f, item, errors) }.join
    preview = ""
    if name == "projects" && item["id"] && item["published"] != false && !Store.item_ph?(item)
      slug = Store.slugify(item["slug"].to_s.empty? ? item["title"] : item["slug"])
      preview = %(<a class="btn" href="/projeler/#{h slug}.html" target="_blank" rel="noopener">Sayfayı görüntüle ↗</a>)
    elsif name == "blog" && item["id"] && item["published"]
      slug = Store.slugify(item["slug"].to_s.empty? ? item["title"] : item["slug"])
      preview = %(<a class="btn" href="/blog/#{h slug}.html" target="_blank" rel="noopener">Yazıyı görüntüle ↗</a>)
    end
    del = item["id"] ? post_button(url("/icerik/#{name}/#{h item['id']}/sil"), "Sil", cls: "btn danger", confirm: "Bu kayıt kalıcı olarak silinsin mi? (Otomatik yedek alınır.)") : ""
    errsum = errors.empty? ? "" : %(<div class="flash err" role="alert">Kaydedilmedi: işaretli alanları düzeltin.</div>)
    html(res, "#{c[:singular]} düzenle", <<~HTML, status: status)
      <header class="head"><div><h1>#{item['id'] ? h(c[:singular]) + ' düzenle' : 'Yeni ' + h(c[:singular].downcase)}</h1><p class="muted"><a href="#{url("/icerik/#{name}")}">← #{h c[:title]}</a></p></div>
        <div class="actions">#{preview}#{del}</div></header>
      #{errsum}
      <form class="card form" novalidate method="post" action="#{url("/icerik/#{name}/kaydet")}"#{multipart ? ' enctype="multipart/form-data"' : ''}>
        #{csrf_field}<input type="hidden" name="id" value="#{h item['id']}">
        #{fields}
        <div class="form-actions"><button class="btn primary" type="submit">Kaydet ve yayınla</button><a class="btn" href="#{url("/icerik/#{name}")}">Vazgeç</a></div>
      </form>
    HTML
  end

  def save_item(req, res, name, ip)
    c = col(name)
    p = params(req)
    id = p["id"].to_s
    existing = id.empty? ? {} : (@app.repo.find(name, id) or return nf(res))
    item, errors = Store.clean(c[:fields], p, existing)
    item["id"] = id.empty? ? SecureRandom.hex(6) : id

    # Görseller
    c[:fields].select { |f| f[:type] == :image }.each do |f|
      k = f[:key]
      if (up = p["#{k}__file"]).is_a?(Hash)
        begin
          path, w, hh = @app.repo.save_upload(name, up)
          item[k], item["#{k}W"], item["#{k}H"] = path, w, hh
        rescue ArgumentError => e
          errors[k] = e.message
        end
      elsif p["#{k}__remove"]
        item[k] = ""; item.delete("#{k}W"); item.delete("#{k}H")
      end
    end

    # Koleksiyona özel kurallar
    if %w[projects blog].include?(name) && errors.empty?
      slug = Store.slugify(item["slug"].to_s.empty? ? item["title"] : item["slug"])
      clash = @app.repo.list(name).any? { |o| o["id"] != item["id"] && Store.slugify(o["slug"].to_s.empty? ? o["title"] : o["slug"]) == slug && !Store.item_ph?(o) }
      errors[item["slug"].to_s.empty? ? "title" : "slug"] = "Bu adres başka bir kayıtta kullanılıyor; farklı bir adres (slug) girin." if clash && !slug.empty?
    end
    if name == "stats" && !Store.ph?(item["value"]) && item["value"].to_s !~ /\A\d+(\.\d+)?\z/
      errors["value"] = "Yalnızca rakam girin (örn. 48)."
    end
    item["updated"] = Date.today.iso8601 if name == "blog"

    unless errors.empty?
      return edit_form(res, name, nil, item: item, errors: errors, status: 422)
    end
    @app.repo.upsert(name, item)
    audit(ip, "#{name} KAYDEDİLDİ #{item['id']} (#{item['title'] || item['name'] || item['label']})")
    msg = name == "testimonials" && item["published"] != false && !item["permission"] && !Store.ph?(item["quote"]) ?
      "Kaydedildi. Not: “yayın izni alındı” işaretlenmediği için bu yorum sitede görünmeyecek." : "Kaydedildi."
    build_and_flash(msg)
    redirect(res, url("/icerik/#{name}/#{item['id']}"))
  end

  def item_action(res, name, id, act, ip)
    case act
    when "sil"
      @app.repo.delete(name, id) or return nf(res)
      audit(ip, "#{name} SİLİNDİ #{id}")
      build_and_flash("Kayıt silindi (yedeği data/yedekler/ klasöründe).")
    else
      @app.repo.move(name, id, act == "yukari" ? "up" : "down")
      build_and_flash("Sıralama güncellendi.")
    end
    redirect(res, url("/icerik/#{name}"))
  end

  # ------------------------------------------------------------------
  # Firma bilgileri / ayarlar
  # ------------------------------------------------------------------
  def settings(res, values: nil, errors: {}, status: 200)
    cfg = @app.repo.config
    flat = values || Store::SETTINGS.flat_map { |_, fs| fs }.each_with_object({}) { |f, h| h[f[:key]] = Store.dig(cfg, f[:key]) }
    groups = Store::SETTINGS.map do |g, fs|
      %(<fieldset class="card"><legend>#{h g}</legend>#{fs.map { |f| field_html(f, flat, errors) }.join}</fieldset>)
    end.join
    errsum = errors.empty? ? "" : %(<div class="flash err" role="alert">Kaydedilmedi: işaretli alanları düzeltin.</div>)
    html(res, "Firma Bilgileri", <<~HTML, status: status)
      <header class="head"><div><h1>Firma Bilgileri ve Ayarlar</h1><p class="muted">Köşeli parantezli değerler yer tutucudur; gerçek bilgilerle değiştirin. Boş bırakılan isteğe bağlı alanlar sitede gösterilmez.</p></div></header>
      #{errsum}
      <form class="form" novalidate method="post" action="#{url('/ayarlar')}">#{csrf_field}#{groups}
        <div class="form-actions sticky"><button class="btn primary" type="submit">Kaydet ve yayınla</button></div></form>
    HTML
  end

  def save_settings(req, res, ip)
    fields = Store::SETTINGS.flat_map { |_, fs| fs }
    vals, errors = Store.clean(fields, params(req), {})
    return settings(res, values: vals, errors: errors, status: 422) unless errors.empty?
    cfg = @app.repo.config
    vals.each { |k, v| Store.bury(cfg, k, v) }
    @app.repo.save_config(cfg)
    audit(ip, "AYARLAR KAYDEDİLDİ")
    build_and_flash("Ayarlar kaydedildi.")
    redirect(res, url("/ayarlar"))
  end

  # ------------------------------------------------------------------
  # Sayfa SEO (başlık / açıklama)
  # ------------------------------------------------------------------
  def page_list
    Dir[File.join(@app.root, "src", "pages", "*.html")].sort.map do |f|
      raw = File.read(f)
      meta = JSON.parse(raw[/\A\s*<!--PAGE\s*(\{.*?\})\s*-->/m, 1] || "{}") rescue {}
      [File.basename(f), meta]
    end + [["blog.html", { "title" => "Blog | Web Tasarım, SEO ve Dijital Pazarlama | Marka", "description" => "(otomatik)" }]]
  end

  def seo(res, values: nil, errors: {}, status: 200)
    ov = values || @app.repo.pages_seo
    rows = page_list.map do |file, meta|
      next if meta["noindex"]
      o = ov[file] || {}
      tf = { key: "#{file}|title", label: "Başlık (title)", type: :text, max: 70, hint: "Önerilen 30–65 karakter. Boş: varsayılan → #{meta['title']}" }
      df = { key: "#{file}|description", label: "Açıklama (meta description)", type: :textarea, rows: 2, max: 170, hint: "Önerilen 110–165 karakter. Boş: varsayılan → #{meta['description']}" }
      vals = { tf[:key] => o["title"].to_s, df[:key] => o["description"].to_s }
      %(<fieldset class="card"><legend>#{h file}</legend>#{field_html(tf, vals, errors)}#{field_html(df, vals, errors)}</fieldset>)
    end.compact.join
    errsum = errors.empty? ? "" : %(<div class="flash err" role="alert">Kaydedilmedi: işaretli alanları düzeltin.</div>)
    html(res, "Sayfa SEO", <<~HTML, status: status)
      <header class="head"><div><h1>Sayfa SEO</h1><p class="muted">Google arama sonuçlarında görünen başlık ve açıklamalar. Boş bırakılan alanlarda sitedeki varsayılan metin kullanılır. Proje ve blog sayfalarının SEO alanları kendi kayıtlarındadır.</p></div></header>
      #{errsum}
      <form class="form" novalidate method="post" action="#{url('/seo')}">#{csrf_field}#{rows}
        <div class="form-actions sticky"><button class="btn primary" type="submit">Kaydet ve yayınla</button></div></form>
    HTML
  end

  def save_seo(req, res, ip)
    p = params(req)
    out = {}
    errors = {}
    files = page_list.map(&:first)
    files.each do |file|
      t = p["#{file}|title"].to_s.gsub(/\s+/, " ").strip
      d = p["#{file}|description"].to_s.gsub(/\s+/, " ").strip
      errors["#{file}|title"] = "En fazla 70 karakter." if t.length > 70
      errors["#{file}|description"] = "En fazla 170 karakter." if d.length > 170
      out[file] = { "title" => t, "description" => d }.reject { |_, v| v.empty? }
    end
    out.reject! { |_, v| v.empty? }
    used_t = out.values.map { |v| v["title"] }.compact
    out.each { |f, v| errors["#{f}|title"] = "Bu başlık başka bir sayfada da kullanılıyor." if v["title"] && used_t.count(v["title"]) > 1 }
    return seo(res, values: out, errors: errors, status: 422) unless errors.empty?
    @app.repo.save_pages(out)
    audit(ip, "SAYFA SEO KAYDEDİLDİ")
    build_and_flash("SEO bilgileri kaydedildi.")
    redirect(res, url("/seo"))
  end

  # ------------------------------------------------------------------
  # Güvenlik: parola, 2 adımlı doğrulama, oturumlar, kayıtlar
  # ------------------------------------------------------------------
  def security(res, error: nil, pending: nil)
    acct = @app.account.data
    totp = acct["totp"]
    log = @app.audit_tail(40).reverse.map { |l| "<li><code>#{h l}</code></li>" }.join
    totp_html = if totp
      <<~HTML
        <p class="ok-text">✔ İki adımlı doğrulama açık.</p>
        <form method="post" action="#{url('/guvenlik/2fa-kapat')}" class="form inline-form">#{csrf_field}
          <label>Parola<input type="password" name="parola" autocomplete="current-password" required></label>
          <label>Doğrulama kodu<input name="kod" inputmode="numeric" required maxlength="7"></label>
          <button class="btn danger" type="submit">Kapat</button></form>
      HTML
    elsif pending
      uri = "otpauth://totp/#{URI.encode_www_form_component("WebAjans Yönetim")}:#{URI.encode_www_form_component(acct['username'])}?secret=#{pending}&issuer=#{URI.encode_www_form_component('WebAjans Yönetim')}"
      <<~HTML
        <ol class="steps"><li>Telefonunuzda Google Authenticator veya Microsoft Authenticator uygulamasını açın.</li>
        <li>“Kurulum anahtarı gir” seçeneğiyle şu anahtarı ekleyin (zaman tabanlı):<br><code class="secret">#{h pending.scan(/.{1,4}/).join(' ')}</code></li>
        <li>Uygulamanın gösterdiği 6 haneli kodu aşağıya yazın.</li></ol>
        <details class="small"><summary>otpauth bağlantısı</summary><code class="wrap">#{h uri}</code></details>
        <form method="post" action="#{url('/guvenlik/2fa-onayla')}" class="form inline-form">#{csrf_field}
          <label>Doğrulama kodu<input name="kod" inputmode="numeric" required maxlength="7" autocomplete="one-time-code"></label>
          <button class="btn primary" type="submit">Etkinleştir</button></form>
      HTML
    else
      %(<p class="muted">Kapalı. Açmanız önerilir: parolanız ele geçirilse bile telefonunuzdaki kod olmadan giriş yapılamaz.</p>#{post_button(url('/guvenlik/2fa-baslat'), 'İki adımlı doğrulamayı aç', cls: 'btn primary')})
    end
    html(res, "Güvenlik", <<~HTML)
      <header class="head"><h1>Güvenlik</h1></header>
      #{error ? %(<div class="flash err" role="alert">#{h error}</div>) : ''}
      <div class="cols">
        <section class="card"><h2>Parola değiştir</h2>
          <form method="post" action="#{url("/guvenlik/sifre")}" class="form" novalidate>#{csrf_field}
            <div class="field"><label for="p0">Mevcut parola</label><input id="p0" type="password" name="mevcut" autocomplete="current-password" required></div>
            <div class="field"><label for="p1">Yeni parola</label><input id="p1" type="password" name="yeni" autocomplete="new-password" required minlength="#{Security::MIN_PASSWORD}"><small class="hint">En az #{Security::MIN_PASSWORD} karakter; büyük/küçük harf, rakam ve sembolden en az üçü.</small></div>
            <div class="field"><label for="p2">Yeni parola (tekrar)</label><input id="p2" type="password" name="tekrar" autocomplete="new-password" required></div>
            <button class="btn primary" type="submit">Parolayı değiştir</button></form>
          <p class="muted small">Parola değişince diğer tüm oturumlar kapatılır.</p>
        </section>
        <section class="card"><h2>İki adımlı doğrulama</h2>#{totp_html}</section>
      </div>
      <section class="card"><h2>Oturumlar</h2>
        <p class="muted">Açık oturum: #{@app.sessions.count}. 30 dakika işlem yapılmazsa veya 8 saat dolunca oturum kendiliğinden kapanır.</p>
        #{post_button(url('/guvenlik/oturumlar'), 'Tüm oturumları kapat', cls: 'btn danger', confirm: 'Tüm cihazlardaki oturumlar kapatılsın mı?')}
      </section>
      <section class="card"><h2>Son işlemler</h2><ul class="log">#{log}</ul><p class="muted small">Tam kayıt: <code>data/denetim.log</code></p></section>
      <section class="card"><h2>Bağlantı bilgisi</h2><p class="muted small">Giriş denemesi ve form sınırları bu IP adresine göre uygulanır. Burada kendi IP adresiniz görünmüyorsa (örn. 10.x, 172.x veya sağlayıcının adresi) README → “Render” bölümündeki <code>CLIENT_IP_HEADER</code> ayarına bakın.</p>#{ip_diag}</section>
    HTML
  end

  def change_password(req, res, ip)
    acct = @app.account.data
    cur, nw, rep = param(req, "mevcut"), param(req, "yeni"), param(req, "tekrar")
    unless Security.verify_password(cur, acct["password"])
      @app.login_ip.add(ip)
      audit(ip, "PAROLA DEĞİŞTİRME BAŞARISIZ (mevcut parola hatalı)")
      return security(res, error: "Mevcut parola hatalı.")
    end
    probs = Security.password_problems(nw, acct["username"])
    probs << "Yeni parolalar eşleşmiyor." if nw != rep
    probs << "Yeni parola eskisiyle aynı olamaz." if nw == cur
    return security(res, error: probs.join(" ")) unless probs.empty?
    @app.account.update { |d| d["password"] = Security.hash_password(nw); d["passwordChanged"] = Time.now.utc.iso8601 }
    audit(ip, "PAROLA DEĞİŞTİRİLDİ")
    @app.sessions.destroy_all
    token = @app.sessions.create(acct["username"], ip, req["User-Agent"])
    set_cookie(res, req, COOKIE, token)
    @sess = @app.sessions.get(token)
    flash("ok", "Parola değiştirildi. Diğer tüm oturumlar kapatıldı.")
    redirect(res, url("/guvenlik"))
  end

  def totp_start(res)
    @sess[:totp_pending] = Security.new_totp_secret
    security(res, pending: @sess[:totp_pending])
  end

  def totp_confirm(req, res, ip)
    secret = @sess[:totp_pending] or return redirect(res, url("/guvenlik"))
    step = Security.verify_totp(secret, param(req, "kod"))
    return security(res, error: "Kod doğrulanamadı. Telefonunuzun saatinin doğru olduğundan emin olup tekrar deneyin.", pending: secret) unless step
    @app.account.update { |d| d["totp"] = { "secret" => secret, "lastStep" => step } }
    @sess[:totp_pending] = nil
    audit(ip, "2FA ETKİNLEŞTİRİLDİ")
    flash("ok", "İki adımlı doğrulama etkinleştirildi. Bir sonraki girişte kod istenecek.")
    redirect(res, url("/guvenlik"))
  end

  def totp_disable(req, res, ip)
    acct = @app.account.data
    ok = Security.verify_password(param(req, "parola"), acct["password"]) && acct["totp"] &&
         Security.verify_totp(acct["totp"]["secret"], param(req, "kod"), last_step: acct["totp"]["lastStep"].to_i)
    unless ok
      audit(ip, "2FA KAPATMA BAŞARISIZ")
      return security(res, error: "Parola veya doğrulama kodu hatalı.")
    end
    @app.account.update { |d| d.delete("totp") }
    audit(ip, "2FA KAPATILDI")
    flash("ok", "İki adımlı doğrulama kapatıldı.")
    redirect(res, url("/guvenlik"))
  end
end
