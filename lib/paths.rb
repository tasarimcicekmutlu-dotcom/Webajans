# frozen_string_literal: true
# =========================================================
# Dosya yolları — build.rb, sunucu ve setup-admin.rb ortak kullanır.
#
# Yerelde her şey proje klasöründedir (content/, site.config.json, data/).
# Render gibi geçici dosya sistemli sunucularda WEBAJANS_STATE kalıcı diski gösterir:
#
#   $WEBAJANS_STATE/
#     content/            panelden yönetilen içerik (projeler, blog, yorumlar …)
#     site.config.json    firma bilgileri ve ayarlar
#     uploads/            panelden yüklenen görseller
#     data/               yönetici hesabı, teklif talepleri, yedekler, denetim kaydı (gizli)
#
# İlk açılışta depodaki içerik diske kopyalanır; sonrasında disk esastır (yeni sürüm
# yüklemek panelde yaptığınız değişiklikleri ezmez, yalnızca eksik dosya/alanları tamamlar).
# =========================================================
require "json"
require "fileutils"
require "securerandom"

module Paths
  def self.env(key)
    v = ENV[key].to_s.strip
    v.empty? ? nil : v
  end

  ROOT    = File.expand_path("..", __dir__)
  STATE   = env("WEBAJANS_STATE") && File.expand_path(env("WEBAJANS_STATE"))
  BASE    = STATE || ROOT
  CONTENT = File.join(BASE, "content")
  CONFIG  = File.join(BASE, "site.config.json")
  UPLOADS = STATE ? File.join(STATE, "uploads") : File.join(ROOT, "src", "assets", "img", "uploads")
  DATA    = File.expand_path(env("WEBAJANS_DATA") || File.join(BASE, "data"))
  UPLOAD_URL_PREFIX = "assets/img/uploads/"

  def self.state? ; !STATE.nil?; end

  # Yayında yer tutucu (gerçek olmayan) proje, yorum ve rakamlar hiçbir koşulda gösterilmez
  def self.hide_placeholders? ; ENV["WEBAJANS_HIDE_PLACEHOLDERS"] == "1"; end

  # "assets/img/..." site yolunu diskteki dosyaya çevirir
  def self.asset_file(path)
    if path.start_with?(UPLOAD_URL_PREFIX)
      File.join(UPLOADS, path.delete_prefix(UPLOAD_URL_PREFIX))
    else
      File.join(ROOT, "src", path)
    end
  end

  def self.write_json(file, data)
    tmp = "#{file}.tmp-#{SecureRandom.hex(4)}"
    File.write(tmp, JSON.pretty_generate(data) + "\n")
    File.rename(tmp, file)
  end

  # Depodaki ayarlarda olup diskteki ayarlarda olmayan anahtarları ekler (mevcut değerlere dokunmaz)
  def self.fill_missing(cur, base)
    out = cur.dup
    base.each do |k, v|
      if !out.key?(k)
        out[k] = v
      elsif out[k].is_a?(Hash) && v.is_a?(Hash)
        out[k] = fill_missing(out[k], v)
      end
    end
    out
  end

  # Kalıcı diski hazırlar. Döndürdüğü liste: kopyalanan/tamamlanan dosyalar.
  def self.seed!
    return [] unless state?
    done = []
    FileUtils.mkdir_p([CONTENT, UPLOADS])
    FileUtils.mkdir_p(DATA, mode: 0o700)
    File.chmod(0o700, DATA)

    Dir[File.join(ROOT, "content", "*.json")].sort.each do |f|
      dest = File.join(CONTENT, File.basename(f))
      next if File.exist?(dest)
      FileUtils.cp(f, dest)
      done << "content/#{File.basename(f)}"
    end

    repo_cfg = JSON.parse(File.read(File.join(ROOT, "site.config.json")))
    if File.exist?(CONFIG)
      cur = JSON.parse(File.read(CONFIG))
      merged = fill_missing(cur, repo_cfg)
      if merged != cur
        write_json(CONFIG, merged)
        done << "site.config.json (yeni alanlar eklendi)"
      end
    else
      repo_cfg["showPlaceholderSections"] = false if hide_placeholders?
      write_json(CONFIG, repo_cfg)
      done << "site.config.json"
    end

    Dir[File.join(ROOT, "src", "assets", "img", "uploads", "*")].sort.each do |f|
      dest = File.join(UPLOADS, File.basename(f))
      next if File.exist?(dest) || !File.file?(f)
      FileUtils.cp(f, dest)
      done << "uploads/#{File.basename(f)}"
    end
    done
  end
end
