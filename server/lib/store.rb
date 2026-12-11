# İçerik dosyalarının (content/*.json, site.config.json) güvenli okunması / yazılması,
# alan tanımları (şema), doğrulama, yedekleme ve görsel yükleme.
require "json"
require "fileutils"
require "securerandom"
require "time"
require "date"
require_relative "../../lib/catalog"
require_relative "../../lib/paths"

module Store
  module_function

  def ph?(v) ; v.is_a?(String) && (v.include?("[") || v.include?("example.com")); end
  # Markdown alanları ([bağlantı](…) içerebilir) ve teknik alanlar yer tutucu taramasına girmez
  def item_ph?(i) ; i.reject { |k, _| %w[id theme body description].include?(k) }.values.flatten.any? { |v| ph?(v) }; end

  TR_MAP = { "ç" => "c", "ğ" => "g", "ı" => "i", "ö" => "o", "ş" => "s", "ü" => "u", "â" => "a", "î" => "i", "û" => "u" }
  def slugify(s)
    s.to_s.gsub("İ", "i").gsub("I", "i").downcase.gsub(/[çğıöşüâîû]/) { |c| TR_MAP[c] }
     .gsub(/[^a-z0-9]+/, "-").gsub(/\A-+|-+\z/, "")[0, 80]
  end

  # ------------------------------------------------------------------
  # Koleksiyon şemaları — paneldeki formlar bu tanımlardan üretilir
  # ------------------------------------------------------------------
  F = ->(key, label, type = :text, **o) { { key: key, label: label, type: type }.merge(o) }

  COLLECTIONS = {
    "projects" => {
      title: "Projeler", singular: "Proje", icon: "▦",
      intro: "Portföyünüzdeki gerçek projeler. Her yayındaki proje için /projeler/… adresinde SEO uyumlu bir detay sayfası oluşturulur. Yer tutucu (köşeli parantezli) kayıtlar detay sayfası almaz.",
      list: %w[title category client],
      fields: [
        F["published", "Yayında", :bool, default: true],
        F["featured", "Ana sayfada öne çıkar", :bool, hint: "Ana sayfada en fazla 2 öne çıkan proje gösterilir."],
        F["title", "Proje adı", :text, required: true, max: 120],
        F["slug", "Adres (URL) kısaltması", :slug, max: 80, hint: "Boş bırakırsanız proje adından üretilir. Örn. cicek-dunyasi → /projeler/cicek-dunyasi.html"],
        F["client", "Müşteri / firma adı", :text, max: 120, hint: "Müşterinizin adını yalnızca izni varsa yazın; yoksa sektör yazabilirsiniz (örn. “İstanbul’da bir çiçekçi”)."],
        F["category", "Kategori", :select, options: Catalog::CATEGORIES, required: true],
        F["tags", "Etiketler", :list, hint: "Virgülle ayırın. Örn. E-Ticaret, WooCommerce"],
        F["summary", "Kısa açıklama", :textarea, required: true, max: 300, rows: 3, hint: "Kartlarda ve arama sonuçlarında görünür (en fazla 300 karakter)."],
        F["description", "Detaylı açıklama", :markdown, max: 8000, rows: 10, hint: "Proje detay sayfasında görünür. ## Başlık, - madde, **kalın**, [bağlantı](https://...) kullanabilirsiniz."],
        F["technologies", "Kullanılan teknolojiler", :list, hint: "Virgülle ayırın. Örn. WordPress, WooCommerce, PHP, Google Analytics 4"],
        F["image", "Proje görseli", :image, hint: "PNG, JPG veya WebP · en fazla 5 MB · önerilen 1600×1000 piksel ekran görüntüsü."],
        F["imageAlt", "Görsel açıklaması (alt metin)", :text, max: 160, hint: "Görme engelli kullanıcılar ve Google için. Boşsa proje adından üretilir."],
        F["url", "Canlı site bağlantısı", :url, max: 300, hint: "https:// ile başlamalı. Boş bırakırsanız bağlantı gösterilmez."],
        F["result", "Ölçülebilir sonuç", :text, max: 140, hint: "Yalnızca gerçek ve doğrulanabilir bir sonuç yazın (örn. “Mobil hız puanı 42 → 91”). Emin değilseniz boş bırakın."],
        F["year", "Yıl", :text, max: 4, pattern: /\A(19|20)\d\d\z/, pattern_msg: "4 haneli yıl girin (örn. 2025)."],
        F["theme", "Görsel yoksa kart rengi", :select, options: Catalog::THEMES],
        F["seoTitle", "SEO başlığı (isteğe bağlı)", :text, max: 70],
        F["seoDescription", "SEO açıklaması (isteğe bağlı)", :textarea, max: 165, rows: 2],
      ],
    },
    "references" => {
      title: "Referanslar", singular: "Referans", icon: "◎",
      intro: "Birlikte çalıştığınız firmalar. En az bir referans eklendiğinde ana sayfada ve Projelerimiz sayfasında “Referanslarımız” bölümü görünür. Logo kullanmadan önce firmanın iznini alın.",
      list: %w[name sector],
      fields: [
        F["published", "Yayında", :bool, default: true],
        F["name", "Firma adı", :text, required: true, max: 100],
        F["sector", "Sektör", :text, max: 60, hint: "Örn. Çiçekçi, Pet Shop, Restoran"],
        F["logo", "Logo", :image, hint: "Şeffaf arka planlı PNG veya WebP önerilir · en fazla 5 MB."],
        F["url", "Web sitesi", :url, max: 300],
      ],
    },
    "testimonials" => {
      title: "Müşteri Yorumları", singular: "Yorum", icon: "❝",
      intro: "Yalnızca müşterinizin yazılı izniyle, kendi ifadeleriyle verdiği gerçek yorumları ekleyin. “İzin alındı” işaretli olmayan gerçek yorumlar sitede yayınlanmaz.",
      list: %w[name company],
      fields: [
        F["published", "Yayında", :bool, default: true],
        F["permission", "Müşteriden yayın izni alındı", :bool, hint: "Zorunlu: işaretlenmeden yorum sitede görünmez."],
        F["quote", "Yorum", :textarea, required: true, max: 600, rows: 4],
        F["name", "Ad Soyad", :text, required: true, max: 80],
        F["role", "Unvan", :text, max: 80],
        F["company", "Firma", :text, max: 100],
      ],
    },
    "blog" => {
      title: "Blog Yazıları", singular: "Yazı", icon: "✎",
      intro: "En az bir yazı yayınlandığında menüye “Blog” eklenir; /blog.html ve her yazı için /blog/… sayfası oluşturulur.",
      list: %w[title date],
      fields: [
        F["published", "Yayında", :bool, default: false, hint: "Taslak olarak kaydetmek için işareti kaldırın."],
        F["title", "Başlık", :text, required: true, max: 120],
        F["slug", "Adres (URL) kısaltması", :slug, max: 80, hint: "Boşsa başlıktan üretilir."],
        F["date", "Yayın tarihi", :date, required: true],
        F["excerpt", "Özet", :textarea, required: true, max: 300, rows: 3, hint: "Liste sayfasında ve arama sonuçlarında görünür."],
        F["image", "Kapak görseli", :image],
        F["imageAlt", "Kapak görseli açıklaması", :text, max: 160],
        F["body", "Yazı içeriği", :markdown, required: true, max: 40_000, rows: 18, hint: "Paragraflar arasında boş satır bırakın. ## Ara başlık, ### Alt başlık, - madde, 1. numaralı madde, **kalın**, *italik*, [bağlantı](https://...)."],
        F["seoTitle", "SEO başlığı (isteğe bağlı)", :text, max: 70],
        F["seoDescription", "SEO açıklaması (isteğe bağlı)", :textarea, max: 165, rows: 2],
      ],
    },
    "services" => {
      title: "Hizmet Kartları", singular: "Hizmet kartı", icon: "◆",
      intro: "Ana sayfadaki “Hizmetlerimiz” kartları. Hizmet sayfalarının başlık ve açıklamalarını “Sayfa SEO” bölümünden düzenleyebilirsiniz.",
      list: %w[title link],
      fields: [
        F["published", "Yayında", :bool, default: true],
        F["title", "Başlık", :text, required: true, max: 60],
        F["icon", "İkon", :select, options: Catalog::SERVICE_ICONS, required: true],
        F["summary", "Açıklama", :textarea, required: true, max: 220, rows: 3],
        F["link", "Bağlantı", :link, max: 120, hint: "Örn. e-ticaret.html veya web-tasarim-ozel-yazilim.html#kurumsal-web"],
      ],
    },
    "stats" => {
      title: "Rakamlar", singular: "Rakam", icon: "#",
      intro: "Hakkımızda sayfasındaki sayaçlar. Yalnızca doğrulanabilir gerçek değerler girin; tüm kayıtları silerseniz bölüm gizlenir.",
      list: %w[value label],
      fields: [
        F["value", "Değer", :text, required: true, max: 12, hint: "Yalnızca rakam (örn. 48) — sayaç animasyonu için."],
        F["suffix", "Ek", :text, max: 4, hint: "Örn. + veya %"],
        F["label", "Açıklama", :text, required: true, max: 40],
      ],
    },
  }.freeze

  # ------------------------------------------------------------------
  # Firma bilgileri ve ayarlar (site.config.json)
  # ------------------------------------------------------------------
  SETTINGS = [
    ["Marka ve firma", [
      F["brand", "Marka adı", :text, required: true, max: 40],
      F["companyTitle", "Ticari unvan", :text, required: true, max: 160, hint: "Vergi levhasındaki tam unvan (örn. … Dijital Hizmetler Ltd. Şti.). Footer ve KVKK metninde kullanılır."],
      F["siteUrl", "Alan adı (site adresi)", :url, required: true, max: 120, hint: "https:// ile, sonda / olmadan (örn. https://www.alanadiniz.com). Canonical, sitemap ve sosyal paylaşımlarda kullanılır."],
    ]],
    ["İletişim", [
      F["contact.phoneDisplay", "Telefon (görünen)", :text, max: 30, hint: "Örn. 0532 123 45 67"],
      F["contact.phone", "Telefon (arama bağlantısı)", :text, max: 20, pattern: /\A\+?\d{10,15}\z/, pattern_msg: "Yalnızca rakam, uluslararası biçimde (örn. +905321234567).", hint: "Örn. +905321234567"],
      F["contact.phone2Display", "2. telefon (görünen)", :text, max: 30, hint: "İsteğe bağlı. Boş bırakılırsa gösterilmez."],
      F["contact.phone2", "2. telefon (arama bağlantısı)", :text, max: 20, pattern: /\A(\+?\d{10,15})?\z/, pattern_msg: "Yalnızca rakam, uluslararası biçimde (örn. +905321234567).", hint: "Örn. +905321234567"],
      F["contact.whatsappNumber", "WhatsApp numarası", :text, max: 15, pattern: /\A\d{10,15}\z/, pattern_msg: "Başında + olmadan, ülke koduyla yalnızca rakam (örn. 905321234567).", hint: "Ülke koduyla, + olmadan: 905321234567"],
      F["contact.whatsappMessage", "WhatsApp hazır mesajı", :text, max: 200],
      F["contact.email", "E-posta", :email, max: 120],
      F["contact.address", "Açık adres", :text, max: 200, hint: "Boş bırakırsanız sitede adres gösterilmez (yalnızca online hizmet veriyorsanız)."],
      F["contact.district", "İlçe", :text, max: 40],
      F["contact.city", "Şehir", :text, max: 40],
      F["contact.mapsUrl", "Google Haritalar bağlantısı", :url, max: 300, hint: "İsteğe bağlı. Boşsa adresten otomatik oluşturulur. Google Haritalar'daki işletme sayfanızın https:// bağlantısını yapıştırabilirsiniz."],
      F["contact.workingHours", "Çalışma saatleri", :text, max: 80, hint: "Örn. Hafta içi 09:00 – 18:00"],
    ]],
    ["Sosyal medya", [
      F["social.instagram", "Instagram", :url, max: 200],
      F["social.linkedin", "LinkedIn", :url, max: 200],
      F["social.facebook", "Facebook", :url, max: 200],
      F["social.youtube", "YouTube", :url, max: 200],
    ]],
    ["Google ve form", [
      F["seo.ga4MeasurementId", "Google Analytics 4 ölçüm kimliği", :text, max: 20, pattern: /\AG-[A-Z0-9]{4,15}\z/, pattern_msg: "G-XXXXXXXXXX biçiminde olmalı.", hint: "GA4 → Yönetici → Veri akışları → Ölçüm kimliği. Ziyaretçiye çerez onayı sorulur; yalnızca kabul ederse yüklenir."],
      F["seo.googleSiteVerification", "Search Console doğrulama kodu", :text, max: 100, pattern: /\A[\w-]{10,100}\z/, pattern_msg: "Yalnızca content=\"…\" içindeki kodu yapıştırın.", hint: "Search Console → Mülk ekle → HTML etiketi → content=\"…\" içindeki değer."],
      F["form.endpoint", "Form gönderim adresi", :text, max: 300, pattern: %r{\A(/api/teklif|https://\S+)\z}, pattern_msg: "/api/teklif veya https:// ile başlayan bir adres olmalı.", hint: "Varsayılan /api/teklif (bu sunucu). Yalnızca statik barındırmada Formspree gibi bir servisin https:// adresini girin."],
      F["showPlaceholderSections", "Yer tutucu bölümleri göster", :bool, hint: "Yayından önce kapatın: köşeli parantezli örnek kartlar gizlenir."],
    ]],
  ].freeze

  # ------------------------------------------------------------------
  class Repo
    attr_reader :root, :content_dir, :config_path, :backup_dir

    def initialize(root, data_dir)
      @root = root
      @content_dir = Paths::CONTENT
      @config_path = Paths::CONFIG
      @backup_dir = File.join(data_dir, "yedekler")
      @upload_dir = Paths::UPLOADS
      @mutex = Mutex.new
    end

    def path(name) ; File.join(@content_dir, "#{name}.json"); end
    def list(name) ; File.exist?(path(name)) ? JSON.parse(File.read(path(name))) : []; end
    def pages_seo ; File.exist?(path("pages")) ? JSON.parse(File.read(path("pages"))) : {}; end
    def config ; JSON.parse(File.read(@config_path)); end

    def find(name, id) ; list(name).find { |i| i["id"] == id }; end

    def write_json(file, data)
      @mutex.synchronize do
        backup(file)
        tmp = "#{file}.tmp-#{SecureRandom.hex(4)}"
        File.write(tmp, JSON.pretty_generate(data) + "\n")
        File.rename(tmp, file)
      end
    end

    def save_list(name, items) ; write_json(path(name), items); end
    def save_pages(h) ; write_json(path("pages"), h); end
    def save_config(cfg) ; write_json(@config_path, cfg); end

    def upsert(name, item)
      items = list(name)
      if (i = items.index { |x| x["id"] == item["id"] })
        items[i] = item
      else
        items << item
      end
      save_list(name, items)
    end

    def delete(name, id)
      items = list(name)
      before = items.size
      items.reject! { |x| x["id"] == id }
      save_list(name, items) if items.size != before
      items.size != before
    end

    def move(name, id, dir)
      items = list(name)
      i = items.index { |x| x["id"] == id } or return false
      j = dir == "up" ? i - 1 : i + 1
      return false if j < 0 || j >= items.size
      items[i], items[j] = items[j], items[i]
      save_list(name, items)
      true
    end

    def backup(file)
      return unless File.exist?(file)
      FileUtils.mkdir_p(@backup_dir)
      base = File.basename(file, ".json")
      FileUtils.cp(file, File.join(@backup_dir, "#{base}-#{Time.now.strftime('%Y%m%d-%H%M%S')}-#{SecureRandom.hex(2)}.json"))
      olds = Dir[File.join(@backup_dir, "#{base}-*.json")].sort
      olds.first([olds.size - 30, 0].max).each { |f| File.delete(f) } # her dosya için son 30 yedek
    end

    # Yüklenen görseli doğrula ve yükleme klasörüne (yerelde src/assets/img/uploads/, Render'da kalıcı disk) rastgele adla kaydet
    def save_upload(collection, upload)
      data = upload[:data]
      raise ArgumentError, "Görsel 5 MB'tan büyük olamaz." if data.bytesize > 5 * 1024 * 1024
      raise ArgumentError, "Dosya boş." if data.bytesize < 32
      type, w, h = Images.sniff(data)
      raise ArgumentError, "Yalnızca PNG, JPG veya WebP görseller yüklenebilir." unless type
      raise ArgumentError, "Görsel boyutları okunamadı." unless w.to_i > 0 && h.to_i > 0
      raise ArgumentError, "Görsel çok büyük (en fazla 8000×8000 piksel)." if w > 8000 || h > 8000
      FileUtils.mkdir_p(@upload_dir)
      name = "#{collection}-#{Time.now.strftime('%Y%m%d')}-#{SecureRandom.hex(6)}.#{type}"
      dest = File.join(@upload_dir, name)
      File.binwrite(dest, data)
      File.chmod(0o644, dest)
      w, h = Images.shrink(dest, w, h)
      ["assets/img/uploads/#{name}", w, h]
    end
  end

  # ------------------------------------------------------------------
  # Form verisini şemaya göre temizle ve doğrula → [item, errors]
  # ------------------------------------------------------------------
  def clean(fields, params, existing = {})
    item = existing.dup
    errors = {}
    fields.each do |f|
      k = f[:key]
      raw = params[k]
      v = case f[:type]
          when :bool then params.key?(k) && raw.to_s != "0"
          when :list then raw.to_s.split(/[,\n]/).map(&:strip).reject(&:empty?).uniq.first(30)
          when :image then next
          else raw.to_s.gsub("\r\n", "\n").strip
          end
      if v.is_a?(String)
        v = v.gsub(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/, "")
        v = v.gsub(/\s+/, " ") unless %i[textarea markdown].include?(f[:type])
        errors[k] = "En fazla #{f[:max]} karakter olabilir (şu an #{v.length})." if f[:max] && v.length > f[:max]
        errors[k] ||= "Bu alan zorunludur." if f[:required] && v.empty?
        unless v.empty? || ph?(v) || errors[k]
          case f[:type]
          when :url
            errors[k] = "https:// ile başlayan geçerli bir adres girin." unless v =~ %r{\Ahttps?://[^\s/$.?#][^\s<>"]*\z}i
            v = v.sub(%r{/+\z}, "") if k == "siteUrl"
          when :email
            errors[k] = "Geçerli bir e-posta adresi girin." unless v =~ /\A[^\s@]+@[^\s@]+\.[^\s@]{2,}\z/
          when :date
            errors[k] = "Geçerli bir tarih girin." unless (Date.iso8601(v) rescue nil)
          when :slug
            v = Store.slugify(v)
          when :select
            errors[k] = "Geçersiz seçim." unless f[:options].key?(v)
          when :link
            errors[k] = "Geçersiz bağlantı." unless v =~ %r{\A([\w-]+\.html(\#[\w-]+)?|\#[\w-]+|https://\S+)\z}
          end
          errors[k] ||= f[:pattern_msg] if f[:pattern] && v !~ f[:pattern]
        end
      end
      item[k] = v
    end
    [item, errors]
  end

  # site.config.json için noktalı anahtarları okur / yazar
  def dig(cfg, key) ; key.split(".").reduce(cfg) { |h, k| h.is_a?(Hash) ? h[k] : nil }; end
  def bury(cfg, key, value)
    *path, last = key.split(".")
    h = path.reduce(cfg) { |acc, k| acc[k] ||= {} }
    h[last] = value
  end

  # Yayın öncesi eksik / örnek bilgileri listeler
  def missing_info(repo)
    out = []
    cfg = repo.config
    SETTINGS.each do |group, fields|
      fields.each do |f|
        v = dig(cfg, f[:key])
        next unless v.is_a?(String)
        out << [group, f[:label], ph?(v) ? "örnek değer" : "boş"] if ph?(v) || (v.strip.empty? && %w[brand companyTitle siteUrl contact.phone contact.phoneDisplay contact.whatsappNumber contact.email].include?(f[:key]))
      end
    end
    COLLECTIONS.each do |name, c|
      items = repo.list(name).reject { |i| i["published"] == false }
      phs = items.count { |i| i.reject { |k, _| %w[id theme body description].include?(k) }.values.flatten.any? { |v| ph?(v) } }
      out << [c[:title], "#{phs} kayıt", "yer tutucu"] if phs > 0
    end
    out
  end
end

# ------------------------------------------------------------------
# Görsel türü ve boyutu (yalnızca dosya imzasına bakılır; uzantıya güvenilmez)
# ------------------------------------------------------------------
module Images
  module_function

  def sniff(d)
    d = d.b
    if d.start_with?("\x89PNG\r\n\x1A\n".b) && d.bytesize > 24
      ["png", *d[16, 8].unpack("NN")]
    elsif d.start_with?("\xFF\xD8\xFF".b)
      w, h = jpeg_size(d)
      ["jpg", w, h]
    elsif d[0, 4] == "RIFF" && d[8, 4] == "WEBP"
      w, h = webp_size(d)
      ["webp", w, h]
    end
  end

  def jpeg_size(d)
    i = 2
    while i < d.bytesize - 9
      i += 1 while d.getbyte(i) != 0xFF && i < d.bytesize
      i += 1 while d.getbyte(i) == 0xFF && i < d.bytesize
      marker = d.getbyte(i)
      i += 1
      len = d[i, 2].unpack1("n").to_i
      if [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF].include?(marker)
        h, w = d[i + 3, 4].unpack("nn")
        return [w, h]
      end
      return nil if len < 2
      i += len
    end
    nil
  end

  def webp_size(d)
    case d[12, 4]
    when "VP8 " then w, h = d[26, 4].unpack("vv"); [w & 0x3fff, h & 0x3fff]
    when "VP8L"
      b = d[21, 4].unpack1("V")
      [(b & 0x3fff) + 1, ((b >> 14) & 0x3fff) + 1]
    when "VP8X"
      w = d[24, 3].unpack("C3").each_with_index.sum { |x, i| x << (8 * i) } + 1
      h = d[27, 3].unpack("C3").each_with_index.sum { |x, i| x << (8 * i) } + 1
      [w, h]
    end
  end

  # macOS'ta (sips varsa) 1920 pikselden geniş görselleri küçültür; yoksa olduğu gibi bırakır
  def shrink(path, w, h, max: 1920)
    return [w, h] if w <= max || path.end_with?(".webp")
    sips = "/usr/bin/sips"
    return [w, h] unless File.executable?(sips)
    system(sips, "--resampleWidth", max.to_s, path, out: File::NULL, err: File::NULL)
    t, nw, nh = sniff(File.binread(path))
    t ? [nw, nh] : [w, h]
  end
end
