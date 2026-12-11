require "uri"
#!/usr/bin/env ruby
# =========================================================
# WebAjans — Production build
#
#   ruby build.rb           → src/ + site.config.json  ⇒  dist/
#   ruby build.rb --strict  → yer tutucu bilgi kalırsa hata verir (yayın öncesi)
#
# Harici bağımlılık yoktur (Ruby 2.6+ standart kütüphanesi yeterlidir).
# =========================================================
require "json"
require "fileutils"
require "digest"
require "cgi"
require "set"
require "time"
require "date"
require_relative "lib/catalog"
require_relative "lib/paths"

ROOT   = File.expand_path(__dir__)
SRC    = File.join(ROOT, "src")
CONTENT = Paths::CONTENT # Render'da kalıcı disk (WEBAJANS_STATE)
DIST   = ENV["WEBAJANS_DIST"] ? File.expand_path(ENV["WEBAJANS_DIST"]) : File.join(ROOT, "dist")
STRICT = ARGV.include?("--strict")

$errors   = []
$warnings = []

def err(msg)  ; $errors << msg ; end
def warn!(msg); $warnings << msg; end
def esc(s)    ; CGI.escapeHTML(s.to_s); end

# ---------------------------------------------------------
# Ayarlar
# ---------------------------------------------------------
begin
  CFG = JSON.parse(File.read(Paths::CONFIG))
rescue JSON::ParserError => e
  abort "site.config.json okunamadı (JSON hatası): #{e.message}"
end

# Köşeli parantezli değerler ve example.com yer tutucudur
def ph?(v)   ; v.is_a?(String) && (v.include?("[") || v.include?("example.com")); end
def real?(v) ; v.is_a?(String) && !v.strip.empty? && !ph?(v); end

def cfg(path)
  path.split(".").reduce(CFG) { |h, k| h.is_a?(Hash) ? h[k] : nil }
end

PLACEHOLDERS = []
def scan_placeholders(node, path = [])
  case node
  when Hash  then node.each { |k, v| scan_placeholders(v, path + [k]) unless k.start_with?("_") }
  when Array then node.each_with_index { |v, i| scan_placeholders(v, path + [i]) }
  when String then PLACEHOLDERS << path.join(".") if ph?(node)
  end
end
scan_placeholders(CFG)

# Alan adı henüz girilmediyse Render'ın verdiği adres (RENDER_EXTERNAL_URL) kullanılır
SITE_URL = (real?(CFG["siteUrl"]) || Paths.env("RENDER_EXTERNAL_URL").nil? ? CFG["siteUrl"] : Paths.env("RENDER_EXTERNAL_URL")).to_s.sub(%r{/+\z}, "")
# WEBAJANS_HIDE_PLACEHOLDERS=1 (yayın): yer tutucu proje, yorum ve rakamlar ayardan bağımsız olarak gizlenir
SHOW_PH  = CFG["showPlaceholderSections"] != false && !Paths.hide_placeholders?
ORG_ID   = "#{SITE_URL}/#organization"

def abs_url(path) ; path == "index.html" ? "#{SITE_URL}/" : "#{SITE_URL}/#{path}"; end
def digits(s)     ; s.to_s.gsub(/[^\d+]/, ""); end

contact = CFG["contact"] || {}
ADDRESS_FULL = [contact["address"], contact["district"], contact["city"]].select { |x| real?(x) }.join(", ")
MAPS_URL = if real?(contact["mapsUrl"]) && contact["mapsUrl"].start_with?("https://") then contact["mapsUrl"]
           elsif !ADDRESS_FULL.empty? then "https://www.google.com/maps/search/?api=1&query=" + URI.encode_www_form_component("#{ADDRESS_FULL}, Türkiye")
           end
TOKENS = {
  "BRAND"            => esc(CFG["brand"]),
  "SITE_URL"         => esc(SITE_URL),
  "COMPANY_TITLE"    => esc(Paths.hide_placeholders? && !real?(CFG["companyTitle"]) ? CFG["brand"] : CFG["companyTitle"]),
  "YEAR"             => Time.now.year.to_s,
  "PHONE_DISPLAY"    => esc(contact["phoneDisplay"]),
  "PHONE_HREF"       => real?(contact["phone"]) ? "tel:#{digits(contact['phone'])}" : "#",
  "PHONE_ATTR"       => real?(contact["phone"]) ? "" : 'data-placeholder="Telefon numarası"',
  "PHONE2_DISPLAY"   => esc(contact["phone2Display"]),
  "PHONE2_HREF"      => real?(contact["phone2"]) ? "tel:#{digits(contact['phone2'])}" : "#",
  "MAPS_HREF"        => esc(MAPS_URL.to_s),
  "EMAIL"            => esc(contact["email"]),
  "EMAIL_HREF"       => real?(contact["email"]) ? "mailto:#{esc(contact['email'])}" : "#",
  "EMAIL_ATTR"       => real?(contact["email"]) ? "" : 'data-placeholder="E-posta adresi"',
  "ADDRESS"          => esc(ADDRESS_FULL),
  "WORKING_HOURS"    => esc(contact["workingHours"]),
  "SOCIAL_INSTAGRAM" => esc(cfg("social.instagram")),
  "SOCIAL_LINKEDIN"  => esc(cfg("social.linkedin")),
  "SOCIAL_FACEBOOK"  => esc(cfg("social.facebook")),
  "SOCIAL_YOUTUBE"   => esc(cfg("social.youtube")),
}

# ---------------------------------------------------------
# İkonlar (tek kaynak) — {{ICON:ad}}
# ---------------------------------------------------------
STROKE = 'viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"'
ICONS = {
  "arrow"       => %(<path d="M5 12h14M12 5l7 7-7 7"/>),
  "arrowUpRight"=> %(<path d="M7 17 17 7M7 7h10v10"/>),
  "chevronDown" => %(<path d="m6 9 6 6 6-6"/>),
  "chevronUp"   => %(<path d="m18 15-6-6-6 6"/>),
  "check"       => %(<path d="M20 6 9 17l-5-5"/>),
  "checkCircle" => %(<circle cx="12" cy="12" r="10"/><path d="m8 12 3 3 5-6"/>),
  "code"        => %(<path d="m16 18 6-6-6-6M8 6l-6 6 6 6"/>),
  "building"    => %(<rect x="4" y="2" width="16" height="20" rx="2"/><path d="M9 22v-4h6v4M8 6h.01M16 6h.01M12 6h.01M12 10h.01M12 14h.01M16 10h.01M16 14h.01M8 10h.01M8 14h.01"/>),
  "cart"        => %(<circle cx="8" cy="21" r="1"/><circle cx="19" cy="21" r="1"/><path d="M2.05 2.05h2l2.66 12.42a2 2 0 0 0 2 1.58h9.78a2 2 0 0 0 1.95-1.57l1.65-7.43H5.12"/>),
  "search"      => %(<circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/>),
  "megaphone"   => %(<path d="m3 11 18-5v12L3 14v-3z"/><path d="M11.6 16.8a3 3 0 1 1-5.8-1.6"/>),
  "wrench"      => %(<path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z"/>),
  "phone"       => %(<path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72c.13.96.36 1.9.7 2.81a2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45c.91.34 1.85.57 2.81.7A2 2 0 0 1 22 16.92z"/>),
  "mail"        => %(<rect x="2" y="4" width="20" height="16" rx="2"/><path d="m22 7-10 5L2 7"/>),
  "pin"         => %(<path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/>),
  "clock"       => %(<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>),
  "zap"         => %(<path d="M13 2 3 14h9l-1 8 10-12h-9l1-8z"/>),
  "trending"    => %(<path d="M22 7 13.5 15.5 8.5 10.5 2 17"/><path d="M16 7h6v6"/>),
  "target"      => %(<circle cx="12" cy="12" r="10"/><circle cx="12" cy="12" r="6"/><circle cx="12" cy="12" r="2"/>),
  "eye"         => %(<path d="M2 12s3-7 10-7 10 7 10 7-3 7-10 7-10-7-10-7Z"/><circle cx="12" cy="12" r="3"/>),
  "shield"      => %(<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>),
  "users"       => %(<path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/>),
  "pen"         => %(<path d="M12 20h9M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4Z"/>),
  "chart"       => %(<path d="M3 3v18h18"/><path d="m19 9-5 5-4-4-3 3"/>),
  "message"     => %(<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>),
  "layers"      => %(<path d="m12 2 10 5-10 5L2 7l10-5z"/><path d="m2 17 10 5 10-5M2 12l10 5 10-5"/>),
  "globe"       => %(<circle cx="12" cy="12" r="10"/><path d="M2 12h20M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z"/>),
  "lock"        => %(<rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>),
  "refresh"     => %(<path d="M21 12a9 9 0 1 1-2.64-6.36L21 8"/><path d="M21 3v5h-5"/>),
  "database"    => %(<ellipse cx="12" cy="5" rx="9" ry="3"/><path d="M3 5v14c0 1.66 4 3 9 3s9-1.34 9-3V5"/><path d="M3 12c0 1.66 4 3 9 3s9-1.34 9-3"/>),
  "smartphone"  => %(<rect x="5" y="2" width="14" height="20" rx="2"/><path d="M12 18h.01"/>),
  "layout"      => %(<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M3 9h18M9 21V9"/>),
  "file"        => %(<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><path d="M14 2v6h6M16 13H8M16 17H8M10 9H8"/>),
  "card"        => %(<rect x="1" y="4" width="22" height="16" rx="2"/><path d="M1 10h22"/>),
  "truck"       => %(<path d="M1 3h15v13H1zM16 8h4l3 3v5h-7z"/><circle cx="5.5" cy="18.5" r="2.5"/><circle cx="18.5" cy="18.5" r="2.5"/>),
  "package"     => %(<path d="m16.5 9.4-9-5.19M21 16V8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"/><path d="M3.27 6.96 12 12.01l8.73-5.05M12 22.08V12"/>),
  "link"        => %(<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>),
  "map"         => %(<path d="m1 6 7-4 8 4 7-4v16l-7 4-8-4-7 4z"/><path d="M8 2v16M16 6v16"/>),
  "pointer"     => %(<path d="m3 3 7.07 16.97 2.51-7.39 7.39-2.51L3 3z"/><path d="m13 13 6 6"/>),
  "server"      => %(<rect x="2" y="2" width="20" height="8" rx="2"/><rect x="2" y="14" width="20" height="8" rx="2"/><path d="M6 6h.01M6 18h.01"/>),
  "instagram"   => %(<rect x="2" y="2" width="20" height="20" rx="5"/><circle cx="12" cy="12" r="4"/><circle cx="17.5" cy="6.5" r=".5"/>),
  "linkedin"    => %(<path d="M16 8a6 6 0 0 1 6 6v7h-4v-7a2 2 0 0 0-4 0v7h-4v-7a6 6 0 0 1 6-6zM2 9h4v12H2z"/><circle cx="4" cy="4" r="2"/>),
  "facebook"    => %(<path d="M18 2h-3a5 5 0 0 0-5 5v3H7v4h3v8h4v-8h3l1-4h-4V7a1 1 0 0 1 1-1h3z"/>),
  "youtube"     => %(<path d="M22.54 6.42a2.78 2.78 0 0 0-1.94-2C18.88 4 12 4 12 4s-6.88 0-8.6.46a2.78 2.78 0 0 0-1.94 2A29 29 0 0 0 1 11.75a29 29 0 0 0 .46 5.33A2.78 2.78 0 0 0 3.4 19c1.72.46 8.6.46 8.6.46s6.88 0 8.6-.46a2.78 2.78 0 0 0 1.94-2 29 29 0 0 0 .46-5.25 29 29 0 0 0-.46-5.33z"/><path d="m9.75 15.02 5.75-3.27-5.75-3.27v6.54z"/>),
}
WHATSAPP_PATH = "M17.472 14.382c-.297-.149-1.758-.867-2.03-.967-.273-.099-.471-.148-.67.15-.197.297-.767.966-.94 1.164-.173.199-.347.223-.644.075-.297-.15-1.255-.463-2.39-1.475-.883-.788-1.48-1.761-1.653-2.059-.173-.297-.018-.458.13-.606.134-.133.298-.347.446-.52.149-.174.198-.298.298-.497.099-.198.05-.371-.025-.52-.075-.149-.669-1.612-.916-2.207-.242-.579-.487-.5-.669-.51-.173-.008-.371-.01-.57-.01-.198 0-.52.074-.792.372-.272.297-1.04 1.016-1.04 2.479 0 1.462 1.065 2.875 1.213 3.074.149.198 2.096 3.2 5.077 4.487.709.306 1.262.489 1.694.625.712.227 1.36.195 1.871.118.571-.085 1.758-.719 2.006-1.413.248-.694.248-1.289.173-1.413-.074-.124-.272-.198-.57-.347m-5.421 7.403h-.004a9.87 9.87 0 0 1-5.031-1.378l-.361-.214-3.741.982.998-3.648-.235-.374a9.86 9.86 0 0 1-1.51-5.26c.001-5.45 4.436-9.884 9.888-9.884 2.64 0 5.122 1.03 6.988 2.898a9.825 9.825 0 0 1 2.893 6.994c-.003 5.45-4.437 9.884-9.885 9.884m8.413-18.297A11.815 11.815 0 0 0 12.05 0C5.495 0 .16 5.335.157 11.892c0 2.096.547 4.142 1.588 5.945L.057 24l6.305-1.654a11.882 11.882 0 0 0 5.683 1.448h.005c6.554 0 11.89-5.335 11.893-11.893a11.821 11.821 0 0 0-3.48-8.413Z"

def icon(name)
  return %(<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" focusable="false"><path d="#{WHATSAPP_PATH}"/></svg>) if name == "whatsapp"
  body = ICONS[name] or (err("Bilinmeyen ikon: #{name}") && "")
  %(<svg class="i-#{name}" #{STROKE} aria-hidden="true" focusable="false">#{body}</svg>)
end

# ---------------------------------------------------------
# İçerik koleksiyonları (content/*.json — yönetim panelinden düzenlenir)
# ---------------------------------------------------------
def load_content(name, default)
  path = File.join(CONTENT, "#{name}.json")
  return default unless File.exist?(path)
  JSON.parse(File.read(path))
rescue JSON::ParserError => e
  abort "content/#{name}.json okunamadı (JSON hatası): #{e.message}"
end

RAW = {
  "projects"     => load_content("projects", CFG["projects"] || []),
  "testimonials" => load_content("testimonials", CFG["testimonials"] || []),
  "stats"        => load_content("stats", CFG["stats"] || []),
  "services"     => load_content("services", []),
  "references"   => load_content("references", []),
  "blog"         => load_content("blog", []),
}
PAGE_SEO = load_content("pages", {})

# Yer tutucu taraması (yalnızca yayında görünecek kayıtlar)
RAW.each do |name, list|
  list.each_with_index do |item, i|
    next if item["published"] == false
    scan_placeholders(item.reject { |k, _| %w[id theme body description].include?(k) }, ["content/#{name}", i])
  end
end

# Proje kategorileri (sıra = filtre sırası)
CATEGORIES = Catalog::CATEGORIES

TR_MAP = { "ç" => "c", "ğ" => "g", "ı" => "i", "ö" => "o", "ş" => "s", "ü" => "u", "â" => "a", "î" => "i", "û" => "u" }
def slugify(s)
  s.to_s.gsub("İ", "i").gsub("I", "i").downcase.gsub(/[çğıöşüâîû]/) { |c| TR_MAP[c] }
   .gsub(/[^a-z0-9]+/, "-").gsub(/\A-+|-+\z/, "")[0, 80]
end

def item_ph?(h) ; h.reject { |k, _| %w[id theme body description].include?(k) }.values.flatten.any? { |v| ph?(v) }; end
def published(list) ; (list || []).reject { |h| h["published"] == false }; end
def visible(list) ; published(list).select { |h| SHOW_PH || !item_ph?(h) }; end

PROJECTS = visible(RAW["projects"])
PROJECTS.each { |p| p["slug"] = slugify(p["slug"].to_s.empty? ? p["title"] : p["slug"]) unless item_ph?(p) }
PROJECTS.reject { |p| item_ph?(p) }.group_by { |p| p["slug"] }.each do |slug, list|
  err("content/projects: '#{slug}' adresi birden fazla projede kullanılıyor") if list.size > 1
  err("content/projects: '#{list.first['title']}' için geçerli bir adres (slug) üretilemedi") if slug.to_s.empty?
end
def project_page?(p) ; !item_ph?(p) && !p["slug"].to_s.empty?; end
def project_path(p)  ; "projeler/#{p['slug']}.html"; end

# Yorumlar: yalnızca müşteriden izin alındığı işaretlenmiş gerçek yorumlar yayınlanır
TESTIMONIALS = visible(RAW["testimonials"]).select do |t|
  next true if item_ph?(t)
  warn!("content/testimonials: '#{t['name']}' yorumu için izin işaretlenmediğinden yayınlanmadı") unless t["permission"]
  t["permission"]
end
STATS      = visible(RAW["stats"])
SERVICES   = published(RAW["services"])
REFERENCES = published(RAW["references"]).reject { |r| item_ph?(r) }
POSTS      = published(RAW["blog"]).reject { |b| item_ph?(b) }.each { |b| b["slug"] = slugify(b["slug"].to_s.empty? ? b["title"] : b["slug"]) }
                                   .sort_by { |b| b["date"].to_s }.reverse
POSTS.group_by { |b| b["slug"] }.each { |slug, l| err("content/blog: '#{slug}' adresi birden fazla yazıda kullanılıyor") if l.size > 1 || slug.empty? }

FLAGS = {
  "has.projects"     => !PROJECTS.empty?,
  "has.testimonials" => !TESTIMONIALS.empty?,
  "has.stats"        => !STATS.empty?,
  "has.references"   => !REFERENCES.empty?,
  "has.blog"         => !POSTS.empty?,
  "has.ga4"          => false, # aşağıda ayarlanır
}

# Görseller: src/assets/img altındaki dosyalar veya panelden yüklenenler (Paths::UPLOADS)
def image_ok?(path)
  path.to_s =~ %r{\Aassets/img/[\w./-]+\.(png|jpe?g|webp)\z}i && !path.include?("..") && File.file?(Paths.asset_file(path))
end
def check_image(path, where)
  return false if path.to_s.strip.empty?
  return true if image_ok?(path)
  err("#{where}: görsel bulunamadı veya geçersiz → #{path}")
  false
end
def img_tag(path, alt, w: nil, h: nil, cls: nil, eager: false, sizes: nil)
  attrs = [%(src="#{esc path}"), %(alt="#{esc alt}")]
  attrs << %(width="#{w.to_i}" height="#{h.to_i}") if w.to_i > 0 && h.to_i > 0
  attrs << %(class="#{cls}") if cls
  attrs << (eager ? %(fetchpriority="high") : %(loading="lazy"))
  attrs << %(decoding="async")
  attrs << %(sizes="#{sizes}") if sizes
  "<img #{attrs.join(' ')}>"
end

# Basit ve güvenli Markdown (blog ve proje açıklamaları için)
#   ## Başlık, ### Alt başlık, - madde, 1. madde, **kalın**, *italik*, [metin](https://...)
def inline_md(text)
  s = esc(text)
  s = s.gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>').gsub(/(?<![*\w])\*(?!\s)(.+?)(?<!\s)\*(?![*\w])/, '<em>\1</em>')
  s.gsub(/\[([^\]]+)\]\(([^)\s]+)\)/) do
    label, url = $1, CGI.unescapeHTML($2)
    if url =~ %r{\Ahttps?://}i
      %(<a href="#{esc url}" target="_blank" rel="noopener noreferrer">#{label}</a>)
    elsif url =~ %r{\A(mailto:|tel:)|\A[\w./#?=&-]+\z}
      %(<a href="#{esc url}">#{label}</a>)
    else
      label
    end
  end
end

def markdown(text, base_level: 2)
  blocks = text.to_s.gsub("\r\n", "\n").strip.split(/\n{2,}/)
  blocks.map do |blk|
    lines = blk.lines.map(&:rstrip)
    if blk =~ /\A(\#{2,4})\s+(.+)\z/m && lines.size == 1
      lvl = [$1.size - 2 + base_level, 6].min
      "<h#{lvl}>#{inline_md($2.strip)}</h#{lvl}>"
    elsif lines.all? { |l| l =~ /\A\s*[-*]\s+/ }
      "<ul>" + lines.map { |l| "<li>#{inline_md(l.sub(/\A\s*[-*]\s+/, ''))}</li>" }.join + "</ul>"
    elsif lines.all? { |l| l =~ /\A\s*\d+[.)]\s+/ }
      "<ol>" + lines.map { |l| "<li>#{inline_md(l.sub(/\A\s*\d+[.)]\s+/, ''))}</li>" }.join + "</ol>"
    else
      "<p>#{lines.map { |l| inline_md(l.strip) }.join('<br>')}</p>"
    end
  end.join("\n")
end

PH_BADGE = %(<span class="ph-badge">Yer tutucu</span>)
THEMES = {
  "orange" => ["linear-gradient(135deg,#ff6a00,#ff9a4d)", "--mock-bg:#111;--mock-fg:#fff"],
  "dark"   => ["linear-gradient(135deg,#1c1c1c,#3a3a3a)", "--mock-bg:#fff;--mock-fg:#111"],
  "light"  => ["linear-gradient(135deg,#f5f4f1,#d9d6cf)", "--mock-bg:#0a0a0a;--mock-fg:#fff"],
  "warm"   => ["linear-gradient(135deg,#2b1405,#ff6a00)", "--mock-bg:#fff;--mock-fg:#2b1405;--mock-ac:#2b1405"],
}
def mock_thumb(p)
  bg, mock = THEMES[p["theme"]] || THEMES["orange"]
  %(<div class="project-thumb" role="img" aria-label="#{esc p['title']} proje görseli" style="background:#{bg}"><div class="mock" style="#{mock}"><div class="mock-bar"><i></i><i></i><i></i></div><div class="mock-body"><span class="h"></span><span class="p"></span><span class="p s"></span><span class="b"></span><div class="row"><span></span><span></span><span></span></div></div></div></div>)
end

def project_thumb(p, where)
  if check_image(p["image"], where)
    alt = p["imageAlt"].to_s.strip.empty? ? "#{p['title']} web sitesi ekran görüntüsü" : p["imageAlt"]
    %(<div class="project-thumb has-img">#{img_tag(p['image'], alt, w: p['imageW'], h: p['imageH'], sizes: '(max-width: 640px) 100vw, 600px')}</div>)
  else
    mock_thumb(p)
  end
end

def project_card(p, i)
  isph = item_ph?(p)
  cat_label = CATEGORIES[p["category"]]
  tag_list = ([cat_label] + (p["tags"] || [])).compact.map(&:strip).reject(&:empty?).uniq
  tags = tag_list.map { |t| %(<span class="tag">#{esc t}</span>) }.join
  link = if project_page?(p)
    %(<a class="arrow-btn stretched" href="#{project_path(p)}" aria-label="#{esc p['title']} projesinin detayları">#{icon('arrow')}</a>)
  else
    %(<span class="arrow-btn" aria-hidden="true">#{icon('arrow')}</span>)
  end
  result = p["result"].to_s.strip.empty? ? "" : %(<span class="result">#{esc p['result']}</span>)
  techs = (p["technologies"] || []).reject { |t| t.to_s.strip.empty? }
  tech = techs.empty? ? "" : %(<p class="tech-line">#{techs.first(5).map { |t| esc t }.join(' · ')}</p>)
  client = p["client"].to_s.strip.empty? ? "" : "#{esc p['client']} — "
  <<~HTML
    <article class="card project-card reveal#{isph ? ' is-placeholder' : ''}" style="--d:#{(i % 2) * 0.1}s" data-cat="#{esc p['category']}">
      #{isph ? PH_BADGE : ''}
      #{project_thumb(p, "content/projects '#{p['title']}'")}
      <div class="project-info">
        <div><div class="tags">#{tags}</div><h3>#{headline p['title']}</h3><p>#{client}#{esc p['summary']}</p>#{tech}#{result}</div>
        #{link}
      </div>
    </article>
  HTML
end

# Başlıklarda “e-ticaret” gibi tireli kelimeler satır sonunda bölünmesin
def headline(text) ; esc(text).gsub(/[[:alnum:]]+(?:-[[:alnum:]]+)+/) { |w| %(<span class="nowrap">#{w}</span>) }; end

def ph_note(text)
  %(<div class="ph-note reveal" role="note"><strong>Not:</strong>&nbsp;#{text}</div>)
end

def projects_html(limit = nil)
  list = PROJECTS
  if limit
    featured = list.select { |p| p["featured"] }
    list = (featured.empty? ? list : featured).first(limit)
  end
  return %(<p class="empty-note">Proje örneklerimiz çok yakında burada yer alacak.</p>) if list.empty?
  note = list.any? { |p| item_ph?(p) } ? ph_note("Bu kartlar yer tutucudur. Gerçek projelerinizi yönetim panelinden (<code>/yonetim</code> → Projeler) ekleyin; yer tutucuları yayında gizlemek için Ayarlar'dan “Yer tutucu bölümleri göster” seçeneğini kapatın.") : ""
  note + %(<div class="grid grid-2">) + list.each_with_index.map { |p, i| project_card(p, i) }.join + %(</div>)
end

def project_filters_html
  present = PROJECTS.map { |p| p["category"] }.uniq
  cats = CATEGORIES.select { |k, _| present.include?(k) }
  return "" if cats.size < 2
  btns = [%(<button class="filter-btn active" type="button" data-filter="all" aria-pressed="true">Tümü</button>)] +
         cats.map { |k, v| %(<button class="filter-btn" type="button" data-filter="#{k}" aria-pressed="false">#{esc v}</button>) }
  %(<div class="filters reveal" role="group" aria-label="Projeleri kategoriye göre filtrele">#{btns.join}</div>)
end

def initials(name)
  return "?" if ph?(name)
  name.to_s.split.map { |w| w[0] }.first(2).join.upcase
end

def testimonials_html
  note = TESTIMONIALS.any? { |t| item_ph?(t) } ? ph_note("Yorumlar yer tutucudur. Yalnızca müşterilerinizden izin alınmış gerçek yorumları yönetim panelinden (<code>/yonetim</code> → Müşteri Yorumları) ekleyin.") : ""
  cards = TESTIMONIALS.each_with_index.map do |t, i|
    isph = item_ph?(t)
    role = [t["role"], t["company"]].map(&:to_s).reject { |x| x.strip.empty? }.join(", ")
    <<~HTML
      <figure class="card quote-card reveal#{isph ? ' is-placeholder' : ''}" style="--d:#{(i % 3) * 0.1}s">
        #{isph ? PH_BADGE : ''}
        <blockquote>“#{esc t['quote']}”</blockquote>
        <figcaption class="person"><span class="avatar" aria-hidden="true">#{esc initials(t['name'])}</span><div><strong>#{esc t['name']}</strong><span>#{esc role}</span></div></figcaption>
      </figure>
    HTML
  end.join
  note + %(<div class="grid grid-3">#{cards}</div>)
end

def stats_html
  note = STATS.any? { |s| item_ph?(s) } ? ph_note("Rakamlar yer tutucudur. Yalnızca doğrulanabilir gerçek değerleri yönetim panelinden (<code>/yonetim</code> → Rakamlar) girin.") : ""
  boxes = STATS.each_with_index.map do |s, i|
    isph = item_ph?(s)
    v = s["value"].to_s
    value = v =~ /\A\d+(\.\d+)?\z/ ? %(<span data-count="#{v}">#{v}</span>) : esc(v)
    suffix = s["suffix"].to_s.empty? ? "" : %(<span class="accent">#{esc s['suffix']}</span>)
    %(<div class="counter-box reveal#{isph ? ' is-placeholder' : ''}" style="--d:#{i * 0.1}s">#{isph ? PH_BADGE : ''}<strong>#{value}#{suffix}</strong><span>#{esc s['label']}</span></div>)
  end.join
  note + %(<div class="counters">#{boxes}</div>)
end

def services_html
  cards = SERVICES.each_with_index.map do |s, i|
    ic = ICONS.key?(s["icon"]) ? s["icon"] : "layers"
    link = s["link"].to_s.strip
    a = link.empty? ? "" : %(<a href="#{esc link}" class="card-link stretched">Detayları gör #{icon('arrow')}</a>)
    <<~HTML
      <article class="card service-card reveal" style="--d:#{(i % 3) * 0.1}s">
        <span class="num" aria-hidden="true">#{format('%02d', i + 1)}</span>
        <div class="icon-box">#{icon(ic)}</div>
        <h3>#{esc s['title']}</h3>
        <p>#{esc s['summary']}</p>
        #{a}
      </article>
    HTML
  end.join
  %(<div class="grid grid-3">#{cards}</div>)
end

def references_html
  items = REFERENCES.each_with_index.map do |r, i|
    inner = if check_image(r["logo"], "content/references '#{r['name']}'")
      img_tag(r["logo"], "#{r['name']} logosu", w: r["logoW"], h: r["logoH"])
    else
      %(<span class="ref-name">#{esc r['name']}</span>)
    end
    sector = r["sector"].to_s.strip.empty? ? "" : %(<small>#{esc r['sector']}</small>)
    body = %(<div class="ref-logo">#{inner}</div>#{sector})
    if real?(r["url"]) && r["url"] =~ %r{\Ahttps?://}
      %(<li class="ref-item reveal" style="--d:#{(i % 4) * 0.08}s"><a href="#{esc r['url']}" target="_blank" rel="noopener noreferrer" aria-label="#{esc r['name']} (yeni sekmede açılır)">#{body}</a></li>)
    else
      %(<li class="ref-item reveal" style="--d:#{(i % 4) * 0.08}s"><div>#{body}</div></li>)
    end
  end
  %(<ul class="ref-grid">#{items.join}</ul>)
end

TR_MONTHS = %w[Ocak Şubat Mart Nisan Mayıs Haziran Temmuz Ağustos Eylül Ekim Kasım Aralık]
def tr_date(d)
  t = Date.parse(d.to_s) rescue nil
  t ? "#{t.day} #{TR_MONTHS[t.month - 1]} #{t.year}" : ""
end
def post_path(b) ; "blog/#{b['slug']}.html"; end

def post_card(b, i, heading = "h2")
  cover = check_image(b["image"], "content/blog '#{b['title']}'") ?
    %(<div class="post-thumb">#{img_tag(b['image'], b['imageAlt'].to_s.strip.empty? ? b['title'] : b['imageAlt'], w: b['imageW'], h: b['imageH'])}</div>) : ""
  <<~HTML
    <article class="card post-card reveal" style="--d:#{(i % 3) * 0.1}s">
      #{cover}
      <div class="post-body">
        <time datetime="#{esc b['date']}">#{tr_date(b['date'])}</time>
        <#{heading}>#{headline b['title']}</#{heading}>
        <p>#{esc b['excerpt']}</p>
        <a href="#{post_path(b)}" class="card-link stretched">Yazıyı oku #{icon('arrow')}</a>
      </div>
    </article>
  HTML
end

def blog_list_html
  %(<div class="grid grid-3">#{POSTS.each_with_index.map { |b, i| post_card(b, i) }.join}</div>)
end

def blog_preview_html
  %(<div class="grid grid-3">#{POSTS.first(3).each_with_index.map { |b, i| post_card(b, i, 'h3') }.join}</div>)
end

# ---------------------------------------------------------
# Sayfalar
# ---------------------------------------------------------
partial = ->(n) { File.read(File.join(SRC, "partials", "#{n}.html")) }
P_HEADER, P_FOOTER, P_FLOAT, P_CTA = %w[header footer float cta].map(&partial)

pages = Dir[File.join(SRC, "pages", "*.html")].sort.map do |f|
  raw = File.read(f)
  m = raw.match(/\A\s*<!--PAGE\s*(\{.*?\})\s*-->\s*/m)
  abort "#{File.basename(f)}: sayfa başında <!--PAGE {...} --> bilgisi yok." unless m
  begin
    meta = JSON.parse(m[1])
  rescue JSON::ParserError => e
    abort "#{File.basename(f)}: PAGE bilgisinde JSON hatası: #{e.message}"
  end
  meta["file"] = File.basename(f)
  meta["body"] = raw[m.end(0)..-1]
  meta["mtime"] = File.mtime(f)
  meta
end

# Yönetim panelinden girilen sayfa başlığı / açıklaması (content/pages.json)
pages.each do |meta|
  o = PAGE_SEO[meta["file"]] || {}
  %w[title description].each { |k| meta[k] = o[k].strip if o[k].is_a?(String) && !o[k].strip.empty? }
end

def clip(s, n) ; s = s.to_s.gsub(/\s+/, " ").strip; s.length > n ? s[0, n - 1].sub(/\s+\S*\z/, "") + "…" : s; end
def content_mtime(name) ; f = File.join(CONTENT, "#{name}.json"); File.exist?(f) ? File.mtime(f) : Time.now; end

# Proje detay sayfaları — yalnızca gerçek (yer tutucu olmayan) projeler için
PROJECTS.select { |p| project_page?(p) }.each do |p|
  cat = CATEGORIES[p["category"]] || "Proje"
  techs = (p["technologies"] || []).reject { |t| t.to_s.strip.empty? }
  live = real?(p["url"]) && p["url"] =~ %r{\Ahttps?://}
  cover = check_image(p["image"], "content/projects '#{p['title']}'") ?
    %(<figure class="project-cover reveal">#{img_tag(p['image'], p['imageAlt'].to_s.strip.empty? ? "#{p['title']} web sitesi ekran görüntüsü" : p['imageAlt'], w: p['imageW'], h: p['imageH'], eager: true)}</figure>) :
    %(<div class="project-cover reveal">#{mock_thumb(p)}</div>)
  desc = p["description"].to_s.strip.empty? ? "<p>#{esc p['summary']}</p>" : markdown(p["description"], base_level: 3)
  rows = []
  rows << ["Müşteri", esc(p["client"])] unless p["client"].to_s.strip.empty?
  rows << ["Sektör / Kategori", esc(cat)]
  rows << ["Yıl", esc(p["year"])] unless p["year"].to_s.strip.empty?
  rows << ["Sonuç", %(<span class="result">#{esc p['result']}</span>)] unless p["result"].to_s.strip.empty?
  rows << ["Canlı site", %(<a href="#{esc p['url']}" target="_blank" rel="noopener noreferrer">#{esc p['url'].sub(%r{\Ahttps?://}, '').sub(%r{/\z}, '')}</a>)] if live
  meta_dl = rows.map { |k, v| "<div><dt>#{k}</dt><dd>#{v}</dd></div>" }.join
  tech_html = techs.empty? ? "" : %(<h3 class="meta-title">Kullanılan teknolojiler</h3><div class="tech-grid">#{techs.map { |t| "<span>#{esc t}</span>" }.join}</div>)
  btn_live = live ? %(<a href="#{esc p['url']}" class="btn btn-primary" target="_blank" rel="noopener noreferrer">Canlı Siteyi Ziyaret Et {{ICON:arrowUpRight}}</a>) : ""
  canonical = abs_url(project_path(p))
  img_abs = image_ok?(p["image"]) ? "#{SITE_URL}/#{p['image']}" : nil
  pages << {
    "file" => project_path(p), "absolute" => true, "nav" => "projeler", "schemaType" => "WebPage",
    "title" => clip(p["seoTitle"].to_s.strip.empty? ? "#{p['title']} | #{cat} Projesi | #{CFG['brand']}" : p["seoTitle"], 70),
    "description" => clip(p["seoDescription"].to_s.strip.empty? ? "#{p['title']}: #{p['summary']}" : p["seoDescription"], 165),
    "breadcrumb" => [["Projelerimiz", "projelerimiz.html"], [p["title"]]],
    "ogImage" => (image_ok?(p["image"]) ? p["image"] : nil), "priority" => 0.6, "mtime" => content_mtime("projects"),
    "schemaExtra" => [{
      "@type" => "CreativeWork", "@id" => "#{canonical}#project", "name" => p["title"], "description" => p["summary"],
      "url" => canonical, "creator" => { "@id" => ORG_ID }, "genre" => cat, "inLanguage" => "tr-TR",
    }.merge(img_abs ? { "image" => img_abs } : {}).merge(live ? { "sameAs" => p["url"] } : {})
     .merge(techs.empty? ? {} : { "keywords" => techs.join(", ") })],
    "body" => <<~HTML,
      <section class="page-hero">
        <div class="hero-bg" aria-hidden="true"><div class="grid-bg"></div><div class="orb orb-1"></div></div>
        <div class="container">
          {{BREADCRUMB}}
          <span class="eyebrow reveal">#{esc cat}</span>
          <h1 class="reveal">#{headline p['title']}</h1>
          <p class="lead reveal">#{esc p['summary']}</p>
          <div class="btn-row reveal">#{btn_live}<a href="teklif-al.html" class="btn #{live ? 'btn-ghost' : 'btn-primary'}">Benzer Bir Proje İçin Teklif Al#{live ? '' : ' {{ICON:arrow}}'}</a></div>
        </div>
      </section>
      <section class="section" aria-labelledby="proje-hakkinda">
        <div class="container">
          #{cover}
          <div class="project-detail">
            <div class="prose reveal">
              <h2 id="proje-hakkinda">Proje hakkında</h2>
              #{desc}
            </div>
            <aside class="panel project-meta reveal" aria-labelledby="proje-bilgi">
              <h2 id="proje-bilgi" class="meta-title">Proje bilgileri</h2>
              <dl>#{meta_dl}</dl>
              #{tech_html}
            </aside>
          </div>
          <p class="back-link reveal"><a href="projelerimiz.html">← Tüm projelere dön</a></p>
        </div>
      </section>
      {{CTA}}
    HTML
  }
end

# Blog — en az bir yayınlanmış yazı varsa üretilir
unless POSTS.empty?
  pages << {
    "file" => "blog.html", "nav" => "blog", "schemaType" => "CollectionPage",
    "title" => (PAGE_SEO.dig("blog.html", "title").to_s.strip.empty? ? "Blog | Web Tasarım, SEO ve Dijital Pazarlama | #{CFG['brand']}" : PAGE_SEO["blog.html"]["title"]),
    "description" => (PAGE_SEO.dig("blog.html", "description").to_s.strip.empty? ? "Web tasarım, e-ticaret, Google SEO, Google Ads ve Meta reklam yönetimi üzerine işletmeler için hazırladığımız rehber yazılar ve güncel ipuçları." : PAGE_SEO["blog.html"]["description"]),
    "breadcrumb" => [["Blog"]], "priority" => 0.6, "changefreq" => "weekly", "mtime" => content_mtime("blog"),
    "body" => <<~HTML,
      <section class="page-hero">
        <div class="hero-bg" aria-hidden="true"><div class="grid-bg"></div><div class="orb orb-1"></div></div>
        <div class="container">
          {{BREADCRUMB}}
          <span class="eyebrow reveal">Blog</span>
          <h1 class="reveal">Dijitalde büyümek için <span class="accent">rehber yazılar</span>.</h1>
          <p class="lead reveal">Web tasarım, e-ticaret, SEO ve dijital reklam hakkında işletmenize yol gösterecek içerikler.</p>
        </div>
      </section>
      <section class="section" aria-label="Blog yazıları">
        <div class="container">{{BLOG_LIST}}</div>
      </section>
      {{CTA}}
    HTML
  }
  POSTS.each do |b|
    canonical = abs_url(post_path(b))
    img_abs = image_ok?(b["image"]) ? "#{SITE_URL}/#{b['image']}" : nil
    cover = check_image(b["image"], "content/blog '#{b['title']}'") ?
      %(<figure class="project-cover post-cover reveal">#{img_tag(b['image'], b['imageAlt'].to_s.strip.empty? ? b['title'] : b['imageAlt'], w: b['imageW'], h: b['imageH'], eager: true)}</figure>) : ""
    others = POSTS.reject { |x| x.equal?(b) }.first(3)
    more = others.empty? ? "" : %(<section class="section light" aria-labelledby="diger-yazilar"><div class="container"><div class="section-head"><h2 id="diger-yazilar" class="reveal">Diğer <span class="accent">yazılar</span></h2></div><div class="grid grid-3">#{others.each_with_index.map { |o, i| post_card(o, i, 'h3') }.join}</div></div></section>)
    pages << {
      "file" => post_path(b), "absolute" => true, "nav" => "blog", "schemaType" => "WebPage",
      "title" => clip(b["seoTitle"].to_s.strip.empty? ? "#{b['title']} | #{CFG['brand']} Blog" : b["seoTitle"], 70),
      "description" => clip(b["seoDescription"].to_s.strip.empty? ? b["excerpt"] : b["seoDescription"], 165),
      "breadcrumb" => [["Blog", "blog.html"], [b["title"]]], "ogImage" => (image_ok?(b["image"]) ? b["image"] : nil),
      "priority" => 0.5, "mtime" => (Time.parse(b["updated"].to_s) rescue content_mtime("blog")),
      "schemaExtra" => [{
        "@type" => "BlogPosting", "@id" => "#{canonical}#article", "headline" => b["title"], "description" => b["excerpt"],
        "datePublished" => b["date"], "dateModified" => (b["updated"].to_s.empty? ? b["date"] : b["updated"]),
        "author" => { "@id" => ORG_ID }, "publisher" => { "@id" => ORG_ID }, "mainEntityOfPage" => canonical, "inLanguage" => "tr-TR",
      }.merge(img_abs ? { "image" => img_abs } : {})],
      "body" => <<~HTML,
        <section class="page-hero">
          <div class="hero-bg" aria-hidden="true"><div class="grid-bg"></div><div class="orb orb-1"></div></div>
          <div class="container">
            {{BREADCRUMB}}
            <span class="eyebrow reveal"><time datetime="#{esc b['date']}">#{tr_date(b['date'])}</time></span>
            <h1 class="reveal">#{headline b['title']}</h1>
            <p class="lead reveal">#{esc b['excerpt']}</p>
          </div>
        </section>
        <section class="section">
          <div class="container">
            #{cover}
            <article class="prose post-content reveal">#{markdown(b['body'])}</article>
            <p class="back-link reveal"><a href="blog.html">← Tüm yazılar</a></p>
          </div>
        </section>
        #{more}
        {{CTA}}
      HTML
    }
  end
end

def breadcrumb_html(meta)
  items = [["Ana Sayfa", "index.html"]] + (meta["breadcrumb"] || [])
  lis = items.each_with_index.map do |(name, href), i|
    if i == items.size - 1
      %(<li aria-current="page">#{esc name}</li>)
    else
      %(<li><a href="#{href}">#{esc name}</a></li>)
    end
  end
  %(<nav class="reveal" aria-label="Sayfa konumu"><ol class="breadcrumb">#{lis.join}</ol></nav>)
end

def strip_tags(s) ; CGI.unescapeHTML(s.gsub(/<[^>]+>/, " ")).gsub(/\s+/, " ").strip; end

def faq_items(html)
  html.scan(%r{<details class="faq-item[^"]*"[^>]*>\s*<summary>(.*?)</summary>(.*?)</details>}m).map do |q, a|
    { "@type" => "Question", "name" => strip_tags(q), "acceptedAnswer" => { "@type" => "Answer", "text" => strip_tags(a) } }
  end
end

def org_schema
  o = {
    "@type" => "ProfessionalService", "@id" => ORG_ID, "name" => CFG["brand"], "url" => "#{SITE_URL}/",
    "logo" => "#{SITE_URL}/assets/img/icon-512.png", "image" => "#{SITE_URL}/#{CFG.dig('seo', 'defaultOgImage')}",
    "description" => "Türkiye genelinde web tasarım, özel yazılım, e-ticaret, Google SEO, Google Ads ve Meta reklam yönetimi ile web sitesi bakım hizmetleri.",
    "areaServed" => { "@type" => "Country", "name" => "Türkiye" },
    "knowsLanguage" => "tr",
  }
  c = CFG["contact"] || {}
  o["legalName"] = CFG["companyTitle"] if real?(CFG["companyTitle"])
  o["telephone"] = digits(c["phone"]) if real?(c["phone"])
  phones = [c["phone"], c["phone2"]].select { |p| real?(p) }.map { |p| digits(p) }
  unless phones.empty?
    o["contactPoint"] = phones.map do |p|
      cp = { "@type" => "ContactPoint", "telephone" => p, "contactType" => "customer service", "areaServed" => "TR", "availableLanguage" => "Turkish" }
      cp["email"] = c["email"] if real?(c["email"])
      cp
    end
  end
  o["email"] = c["email"] if real?(c["email"])
  if real?(c["address"]) || real?(c["city"])
    a = { "@type" => "PostalAddress", "addressCountry" => "TR" }
    a["streetAddress"] = c["address"] if real?(c["address"])
    if real?(c["district"])
      a["addressLocality"] = c["district"]
      a["addressRegion"] = c["city"] if real?(c["city"])
    elsif real?(c["city"])
      a["addressLocality"] = c["city"]
    end
    o["address"] = a
    o["hasMap"] = MAPS_URL if MAPS_URL
  end
  same = (CFG["social"] || {}).values.select { |v| real?(v) }
  o["sameAs"] = same unless same.empty?
  o
end

def schema_for(meta, canonical, content)
  graph = [org_schema, {
    "@type" => "WebSite", "@id" => "#{SITE_URL}/#website", "url" => "#{SITE_URL}/", "name" => CFG["brand"],
    "inLanguage" => "tr-TR", "publisher" => { "@id" => ORG_ID },
  }]
  page = {
    "@type" => meta["schemaType"] || "WebPage", "@id" => "#{canonical}#webpage", "url" => canonical,
    "name" => meta["title"], "description" => meta["description"], "inLanguage" => "tr-TR",
    "isPartOf" => { "@id" => "#{SITE_URL}/#website" }, "about" => { "@id" => ORG_ID },
  }
  if meta["file"] != "index.html"
    crumbs = [["Ana Sayfa", "index.html"]] + (meta["breadcrumb"] || [])
    page["breadcrumb"] = { "@id" => "#{canonical}#breadcrumb" }
    graph << {
      "@type" => "BreadcrumbList", "@id" => "#{canonical}#breadcrumb",
      "itemListElement" => crumbs.each_with_index.map { |(n, h), i|
        { "@type" => "ListItem", "position" => i + 1, "name" => n, "item" => h ? abs_url(h) : canonical }
      },
    }
  end
  graph << page
  if (s = meta["service"])
    graph << {
      "@type" => "Service", "@id" => "#{canonical}#service", "name" => s["name"], "serviceType" => s["serviceType"],
      "description" => meta["description"], "url" => canonical, "provider" => { "@id" => ORG_ID },
      "areaServed" => { "@type" => "Country", "name" => "Türkiye" },
    }
  end
  graph.concat(meta["schemaExtra"]) if meta["schemaExtra"]
  faqs = faq_items(content)
  graph << { "@type" => "FAQPage", "@id" => "#{canonical}#faq", "mainEntity" => faqs } unless faqs.empty?
  JSON.generate({ "@context" => "https://schema.org", "@graph" => graph }).gsub("</", "<\\/")
end

INLINE_JS = "document.documentElement.classList.add('js')"
GA4_RAW = CFG.dig("seo", "ga4MeasurementId").to_s.strip
GA4_ID = GA4_RAW =~ /\AG-[A-Z0-9]{4,15}\z/ ? GA4_RAW : nil
err("site.config.json: seo.ga4MeasurementId geçersiz (G-XXXXXXX biçiminde olmalı)") if !GA4_RAW.empty? && !GA4_ID
FLAGS["has.ga4"] = !!GA4_ID
INLINE_JS_HASH = "sha256-#{Digest::SHA256.base64digest(INLINE_JS)}"

def process_ifs(html)
  html.gsub(%r{<!--IF(NOT)? ([\w.]+)-->(.*?)<!--ENDIF \2-->}m) do
    neg, key, inner = $1, $2, $3
    val = FLAGS.key?(key) ? FLAGS[key] : cfg(key)
    present = val.is_a?(String) ? !val.strip.empty? : !!val && val != []
    present ^ !!neg ? inner : ""
  end
end

def nav_attr(key, meta, base)
  if meta["nav"] == key
    %(class="#{base} active" aria-current="page")
  elsif meta["section"] == key
    %(class="#{base} active")
  else
    %(class="#{base}")
  end
end

def tidy_html(html)
  # <pre> blokları dışında girintileri ve boş satırları kaldır, yorumları sil
  parts = html.split(%r{(<pre[\s>].*?</pre>)}m)
  parts.map.with_index do |part, i|
    next part if i.odd?
    part.gsub(/<!--(?!\[).*?-->/m, "").gsub(/^[ \t]+/, "").gsub(/[ \t]+$/, "").gsub(/\n{2,}/, "\n")
  end.join
end

def absolutize(html)
  html.gsub(/(href|src)="(?!(?:[a-z]+:|#|\/))([^"]*)"/) { %(#{$1}="/#{$2}") }
end

ASSET_V = Digest::MD5.hexdigest(
  Dir[File.join(SRC, "assets", "{css,js}", "*")].sort.map { |f| File.read(f) }.join
)[0, 8]

def render(meta)
  file = meta["file"]
  canonical = abs_url(file)
  content = meta["body"].dup

  cta = meta["cta"] || {}
  svc = cta["service"]
  cta_html = P_CTA
    .gsub("{{CTA_CLASS}}", meta["ctaTight"] ? " tight" : "")
    .gsub("{{CTA_TITLE}}", esc(cta["title"] || "Projenizi konuşalım."))
    .gsub("{{CTA_TEXT}}", esc(cta["text"] || "Ücretsiz ön görüşmede ihtiyaçlarınızı dinleyelim; size özel yol haritasını ve teklifi hazırlayalım."))
    .gsub("{{CTA_HREF}}", svc ? "teklif-al.html?hizmet=#{svc}" : "teklif-al.html")
    .gsub("{{CTA_WA}}", esc(cta["wa"] || CFG.dig("contact", "whatsappMessage")))

  content = content
    .gsub("{{CTA}}", cta_html)
    .gsub("{{BREADCRUMB}}", breadcrumb_html(meta))
    .gsub("{{PROJECTS}}") { projects_html }
    .gsub("{{PROJECTS_PREVIEW}}") { projects_html(2) }
    .gsub("{{TESTIMONIALS}}") { testimonials_html }
    .gsub("{{STATS}}") { stats_html }
    .gsub("{{SERVICES}}") { services_html }
    .gsub("{{PROJECT_FILTERS}}") { project_filters_html }
    .gsub("{{REFERENCES}}") { references_html }
    .gsub("{{BLOG_LIST}}") { blog_list_html }
    .gsub("{{BLOG_PREVIEW}}") { blog_preview_html }

  og_img = "#{SITE_URL}/#{meta['ogImage'] || CFG.dig('seo', 'defaultOgImage')}"
  robots = meta["noindex"] ? "noindex, follow" : "index, follow, max-image-preview:large"
  verify = real?(CFG.dig("seo", "googleSiteVerification")) ? %(<meta name="google-site-verification" content="#{esc CFG.dig('seo', 'googleSiteVerification')}">) : ""
  canon_tag = meta["noindex"] ? "" : %(<link rel="canonical" href="#{esc canonical}">)
  title = esc(meta["title"]); desc = esc(meta["description"])

  head = <<~HTML
    <!DOCTYPE html>
    <html lang="tr">
    <head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>#{title}</title>
    <meta name="description" content="#{desc}">
    #{canon_tag}
    <meta name="robots" content="#{robots}">
    <meta name="theme-color" content="#0a0a0a">
    <meta name="format-detection" content="telephone=no">
    <meta property="og:type" content="website">
    <meta property="og:locale" content="tr_TR">
    <meta property="og:site_name" content="#{esc CFG['brand']}">
    <meta property="og:title" content="#{title}">
    <meta property="og:description" content="#{desc}">
    <meta property="og:url" content="#{esc canonical}">
    <meta property="og:image" content="#{esc og_img}">
    <meta property="og:image:width" content="1200">
    <meta property="og:image:height" content="630">
    <meta property="og:image:alt" content="#{esc CFG['brand']} — Web tasarım, e-ticaret, SEO ve dijital reklam ajansı">
    <meta name="twitter:card" content="summary_large_image">
    <meta name="twitter:title" content="#{title}">
    <meta name="twitter:description" content="#{desc}">
    <meta name="twitter:image" content="#{esc og_img}">
    #{verify}
    <link rel="icon" href="favicon.ico" sizes="32x32">
    <link rel="icon" href="assets/img/favicon.svg" type="image/svg+xml">
    <link rel="apple-touch-icon" href="assets/img/apple-touch-icon.png">
    <link rel="manifest" href="site.webmanifest">
    <link rel="preload" href="assets/fonts/space-grotesk-latin.woff2" as="font" type="font/woff2" crossorigin>
    <link rel="preload" href="assets/fonts/manrope-latin.woff2" as="font" type="font/woff2" crossorigin>
    <link rel="stylesheet" href="assets/css/style.css?v=#{ASSET_V}">
    <script>#{INLINE_JS}</script>
    <script type="application/ld+json">#{schema_for(meta, canonical, content)}</script>
    </head>
  HTML

  wa_attr = esc(digits(CFG.dig("contact", "whatsappNumber")).delete("+"))
  wa_attr = "" if ph?(CFG.dig("contact", "whatsappNumber"))
  endpoint = real?(CFG.dig("form", "endpoint")) ? esc(CFG.dig("form", "endpoint")) : ""
  body_open = %(<body data-brand="#{esc CFG['brand']}" data-wa-number="#{wa_attr}" data-wa-msg="#{esc CFG.dig('contact', 'whatsappMessage')}" data-form-endpoint="#{endpoint}"#{GA4_ID ? %( data-ga4="#{GA4_ID}") : ""}>)

  html = [head, body_open, P_HEADER, %(<main id="main">), content, "</main>", P_FOOTER, P_FLOAT,
          %(<script src="assets/js/main.js?v=#{ASSET_V}" defer></script>), "</body>", "</html>"].join("\n")

  html = process_ifs(html)
  html = html.gsub(/\{\{ICON:(\w+)\}\}/) { icon($1) }
  html = html.gsub(/\{\{NAV:(\w+)\}\}/) { nav_attr($1, meta, "nav-link") }
  html = html.gsub(/\{\{SUBNAV:(\w+)\}\}/) { nav_attr($1, meta, "dd-link") }
  html = html.gsub(/\{\{([A-Z][A-Z0-9_]*)\}\}/) { TOKENS.key?($1) ? TOKENS[$1] : (err("#{file}: bilinmeyen değişken {{#{$1}}}") && "") }
  html.scan(/\{\{[^}]*\}\}/).uniq.each { |t| err("#{file}: işlenmemiş şablon ifadesi #{t}") }
  html = absolutize(html) if meta["absolute"]
  tidy_html(html)
end

# ---------------------------------------------------------
# CSS / JS küçültme (güvenli, bağımlılıksız)
# ---------------------------------------------------------
def minify_css(css)
  css.gsub(%r{/\*.*?\*/}m, "")
     .gsub(/\s+/, " ")
     .gsub(/\s*([{};,>])\s*/, '\1')
     .gsub(/:\s+/, ":")
     .gsub(";}", "}")
     .strip
end

def minify_js(js)
  js.gsub(%r{^\s*/\*.*?\*/\s*$}m, "")      # blok yorumlar
    .lines.map(&:strip)
    .reject { |l| l.empty? || l.start_with?("//") }
    .join("\n")
end

# ---------------------------------------------------------
# Çıktıyı üret
# ---------------------------------------------------------
FileUtils.rm_rf(DIST)
FileUtils.mkdir_p(DIST)

# Varlıklar
FileUtils.cp_r(File.join(SRC, "assets"), DIST)
# Kalıcı diskteki yüklenmiş görseller (Render) siteye kopyalanır
if Paths.state? && File.directory?(Paths::UPLOADS)
  up = File.join(DIST, Paths::UPLOAD_URL_PREFIX)
  FileUtils.mkdir_p(up)
  Dir[File.join(Paths::UPLOADS, "*.{png,jpg,jpeg,webp}")].each { |f| FileUtils.cp(f, up) }
end
css_path = File.join(DIST, "assets/css/style.css")
js_path  = File.join(DIST, "assets/js/main.js")
File.write(css_path, minify_css(File.read(css_path)))
File.write(js_path, minify_js(File.read(js_path)))
ico = File.join(SRC, "assets/img/favicon.ico")
FileUtils.cp(ico, File.join(DIST, "favicon.ico")) if File.exist?(ico)

pages.each do |meta|
  %w[title description].each { |k| err("#{meta['file']}: '#{k}' eksik") if meta[k].to_s.strip.empty? }
  out = File.join(DIST, meta["file"])
  FileUtils.mkdir_p(File.dirname(out))
  File.write(out, render(meta))
end

# sitemap.xml
indexable = pages.reject { |m| m["noindex"] }
                 .sort_by { |m| [-(m["priority"] || 0.5).to_f, m["file"]] }
urls = indexable.map do |m|
  "  <url><loc>#{abs_url(m['file'])}</loc><lastmod>#{m['mtime'].strftime('%Y-%m-%d')}</lastmod>" \
  "<changefreq>#{m['changefreq'] || 'monthly'}</changefreq><priority>#{format('%.1f', (m['priority'] || 0.5).to_f)}</priority></url>"
end
File.write(File.join(DIST, "sitemap.xml"), <<~XML)
  <?xml version="1.0" encoding="UTF-8"?>
  <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  #{urls.join("\n")}
  </urlset>
XML

# robots.txt
File.write(File.join(DIST, "robots.txt"), <<~TXT)
  User-agent: *
  Allow: /
  Disallow: /404.html

  Sitemap: #{SITE_URL}/sitemap.xml
TXT

# Web App Manifest
File.write(File.join(DIST, "site.webmanifest"), JSON.pretty_generate({
  "name" => CFG["brand"], "short_name" => CFG["brand"], "lang" => "tr", "start_url" => "/",
  "display" => "browser", "background_color" => "#0a0a0a", "theme_color" => "#0a0a0a",
  "icons" => [
    { "src" => "/assets/img/icon-192.png", "sizes" => "192x192", "type" => "image/png" },
    { "src" => "/assets/img/icon-512.png", "sizes" => "512x512", "type" => "image/png" },
  ],
}))

# Güvenlik başlıkları (Apache .htaccess + Netlify/Cloudflare _headers)
connect = ["'self'"]
script_src = ["'self'", "'#{INLINE_JS_HASH}'"]
img_src = ["'self'", "data:"]
if GA4_ID
  script_src << "https://www.googletagmanager.com"
  connect.concat(%w[https://*.google-analytics.com https://*.analytics.google.com https://*.googletagmanager.com])
  img_src.concat(%w[https://*.google-analytics.com https://*.googletagmanager.com])
end
if real?(CFG.dig("form", "endpoint"))
  origin = CFG.dig("form", "endpoint")[%r{\Ahttps?://[^/]+}]
  connect << origin if origin
end
CSP = [
  "default-src 'self'", "script-src #{script_src.join(' ')}", "style-src 'self' 'unsafe-inline'",
  "img-src #{img_src.join(' ')}", "font-src 'self'", "connect-src #{connect.join(' ')}", "form-action 'self'",
  "frame-ancestors 'none'", "base-uri 'self'", "object-src 'none'", "upgrade-insecure-requests",
].join("; ")
SEC_HEADERS = {
  "Content-Security-Policy" => CSP,
  "X-Content-Type-Options" => "nosniff",
  "X-Frame-Options" => "DENY",
  "Referrer-Policy" => "strict-origin-when-cross-origin",
  "Permissions-Policy" => "camera=(), microphone=(), geolocation=(), payment=(), interest-cohort=()",
  "Cross-Origin-Opener-Policy" => "same-origin",
}
File.write(File.join(DIST, ".htaccess"), <<~HT)
  # WebAjans — Apache / cPanel yapılandırması (build.rb tarafından üretildi)
  Options -Indexes
  ErrorDocument 404 /404.html
  AddType application/manifest+json .webmanifest
  AddType font/woff2 .woff2

  <IfModule mod_rewrite.c>
    RewriteEngine On
    # HTTPS'e yönlendirme (SSL sertifikası kurulduktan sonra açık kalmalıdır)
    RewriteCond %{HTTPS} off
    RewriteCond %{HTTP:X-Forwarded-Proto} !https
    RewriteRule ^ https://%{HTTP_HOST}%{REQUEST_URI} [L,R=301]
    # /index.html → / (yinelenen içerik önlemi)
    RewriteCond %{THE_REQUEST} \\s/index\\.html[\\s?] [NC]
    RewriteRule ^index\\.html$ / [R=301,L]
  </IfModule>

  <IfModule mod_headers.c>
  #{SEC_HEADERS.map { |k, v| %(  Header always set #{k} "#{v}") }.join("\n")}
    # HTTPS kalıcı olarak çalıştığından emin olduktan sonra açın:
    # Header always set Strict-Transport-Security "max-age=31536000; includeSubDomains"
    <FilesMatch "\\.(css|js|woff2|svg|png|ico)$">
      Header set Cache-Control "public, max-age=31536000, immutable"
    </FilesMatch>
    <FilesMatch "\\.(html|xml|txt|webmanifest)$">
      Header set Cache-Control "public, max-age=0, must-revalidate"
    </FilesMatch>
  </IfModule>

  <IfModule mod_deflate.c>
    AddOutputFilterByType DEFLATE text/html text/css application/javascript text/javascript application/json image/svg+xml text/xml application/xml text/plain application/manifest+json
  </IfModule>
HT
File.write(File.join(DIST, "_headers"), <<~H)
  /*
  #{SEC_HEADERS.map { |k, v| "  #{k}: #{v}" }.join("\n")}

  /assets/*
    Cache-Control: public, max-age=31536000, immutable
H

# ---------------------------------------------------------
# Doğrulama
# ---------------------------------------------------------
html_files = Dir[File.join(DIST, "**", "*.html")].sort
rel = ->(f) { f.sub("#{DIST}/", "") }
ids_by_file = {}
html_files.each do |f|
  ids_by_file[rel[f]] = File.read(f).scan(/\sid="([^"]+)"/).flatten
end

titles = Hash.new { |h, k| h[k] = [] }
descs  = Hash.new { |h, k| h[k] = [] }

html_files.each do |f|
  name = rel[f]
  html = File.read(f)
  text = html.gsub(%r{<script.*?</script>}m, "")

  # Başlık hiyerarşisi
  h1 = text.scan(/<h1[\s>]/).size
  err("#{name}: #{h1} adet H1 var (tam 1 olmalı)") unless h1 == 1
  levels = text.scan(/<h([1-6])[\s>]/).flatten.map(&:to_i)
  levels.each_cons(2) do |a, b|
    err("#{name}: başlık seviyesi atlanıyor (H#{a} → H#{b})") if b > a + 1
  end

  # Görsel alt etiketleri
  text.scan(/<img\b[^>]*>/).each { |tag| err("#{name}: alt etiketi olmayan görsel: #{tag[0, 80]}") unless tag =~ /\salt="/ }

  # Yinelenen id
  ids = ids_by_file[name]
  ids.group_by(&:itself).each { |d, a| err("#{name}: yinelenen id=\"#{d}\"") if a.size > 1 }

  # Bağlantılar
  text.scan(/\s(?:href|src)="([^"]*)"/).flatten.uniq.each do |url|
    next if url =~ /\A(https?:|mailto:|tel:|data:)/
    next if url == "#"
    path, frag = url.split("#", 2)
    path = path.to_s.split("?").first.to_s
    target = if path.empty? then name
             elsif path.start_with?("/") then path.sub(%r{\A/+}, "")
             else File.join(File.dirname(name), path).sub(%r{\A\./}, "")
             end
    target = "index.html" if target.empty?
    unless File.exist?(File.join(DIST, target))
      err("#{name}: kırık bağlantı → #{url}")
      next
    end
    if frag && !frag.empty? && target.end_with?(".html") && !(ids_by_file[target] || []).include?(frag)
      err("#{name}: '#{target}' içinde ##{frag} bulunamadı")
    end
  end

  # Güvenli harici bağlantılar
  text.scan(/<a\b[^>]*target="_blank"[^>]*>/).each do |tag|
    err("#{name}: target=_blank bağlantısında rel=noopener yok") unless tag.include?("noopener")
  end

  # JSON-LD
  html.scan(%r{<script type="application/ld\+json">(.*?)</script>}m).flatten.each do |j|
    begin
      JSON.parse(j.gsub("<\\/", "</"))
    rescue JSON::ParserError => e
      err("#{name}: JSON-LD geçersiz: #{e.message[0, 100]}")
    end
  end

  # Meta
  t = html[%r{<title>(.*?)</title>}m, 1].to_s
  d = html[/<meta name="description" content="([^"]*)"/, 1].to_s
  titles[t] << name
  descs[d] << name
  tl = CGI.unescapeHTML(t).length
  dl = CGI.unescapeHTML(d).length
  warn!("#{name}: title #{tl} karakter (önerilen 30-65)") unless (30..65).cover?(tl)
  warn!("#{name}: description #{dl} karakter (önerilen 110-165)") unless (110..165).cover?(dl)
end
titles.each { |t, fs| err("Aynı <title> birden fazla sayfada: #{fs.join(', ')}") if fs.size > 1 }
descs.each  { |d, fs| err("Aynı meta description birden fazla sayfada: #{fs.join(', ')}") if fs.size > 1 }

# ---------------------------------------------------------
# Rapor
# ---------------------------------------------------------
size_kb = ->(p) { (File.size(p) / 1024.0).round(1) }
puts "\n✔ Build tamamlandı → dist/  (#{html_files.size} sayfa, CSS #{size_kb[css_path]} KB, JS #{size_kb[js_path]} KB, sürüm #{ASSET_V})"

unless PLACEHOLDERS.empty?
  puts "\n⚠  Doldurulması gereken yer tutucu bilgiler (site.config.json):"
  PLACEHOLDERS.group_by { |p| p.split(".").first(2).join(".").sub(/\.\d+\z/, "") }.each do |grp, list|
    puts "   • #{grp}#{list.size > 1 ? " (#{list.size} alan)" : ''}"
  end
end
unless $warnings.empty?
  puts "\nUyarılar:"
  $warnings.each { |w| puts "   - #{w}" }
end
if $errors.empty?
  puts "\n✔ Doğrulama: hata yok (başlık hiyerarşisi, bağlantılar, id'ler, alt etiketleri, JSON-LD, meta)."
else
  puts "\n✖ #{$errors.size} hata:"
  $errors.uniq.each { |e| puts "   - #{e}" }
end

if STRICT && !PLACEHOLDERS.empty?
  puts "\n✖ --strict: yer tutucu bilgiler doldurulmadan yayın build'i alınamaz."
  exit 2
end
exit($errors.empty? ? 0 : 1)
