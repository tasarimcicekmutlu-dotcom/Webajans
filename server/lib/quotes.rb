# Teklif / iletişim formu: sunucu tarafı doğrulama, bot koruması, kayıt ve e-posta bildirimi
require "json"
require "securerandom"
require "time"
require "fileutils"
require "net/smtp"

module Quotes
  FIELDS = {
    "ad"      => { label: "Ad Soyad", max: 80 },
    "telefon" => { label: "Telefon", max: 20 },
    "eposta"  => { label: "E-posta", max: 120 },
    "firma"   => { label: "Firma", max: 120 },
    "hizmet"  => { label: "İlgilendiği hizmet", max: 80 },
    "website" => { label: "Mevcut site", max: 200 },
    "butce"   => { label: "Tahmini bütçe", max: 60 },
    "zaman"   => { label: "Başlangıç zamanı", max: 60 },
    "mesaj"   => { label: "Mesaj", max: 2000 },
    "kvkk"    => { label: "KVKK onayı", max: 10 },
    "form"    => { label: "Form", max: 60 },
    "sayfa"   => { label: "Gönderildiği sayfa", max: 160 },
  }.freeze

  module_function

  def str(v, max) ; v.to_s.gsub(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/, "").strip[0, max]; end

  # → [kayıt, hatalar, bot_mu]
  def validate(payload)
    return [nil, { "_" => "Geçersiz istek." }, false] unless payload.is_a?(Hash)
    bot = !payload["_hp"].to_s.strip.empty? || payload["_sure"].to_i.between?(1, 2999)
    rec = {}
    FIELDS.each { |k, f| rec[k] = str(payload[k], f[:max]) if payload.key?(k) }
    e = {}
    e["ad"] = "Lütfen adınızı ve soyadınızı yazın." unless rec["ad"].to_s =~ /\A[\p{L}][\p{L}\s.'-]{1,79}\z/
    e["telefon"] = "Geçerli bir telefon numarası girin (örn. 05XX XXX XX XX)." unless rec["telefon"].to_s.gsub(/[\s()-]/, "") =~ /\A(?:\+?90|0)?[2-5]\d{9}\z/
    e["eposta"] = "Geçerli bir e-posta adresi girin." unless rec["eposta"].to_s =~ /\A[^\s@]+@[^\s@]+\.[^\s@]{2,}\z/
    e["mesaj"] = "En az 10 karakter yazın." if rec["mesaj"].to_s.length < 10
    e["kvkk"] = "Devam etmek için onay vermeniz gerekiyor." unless rec["kvkk"] == "Evet"
    e["hizmet"] = "Lütfen bir seçim yapın." if payload.key?("hizmet") && rec["hizmet"].to_s.empty?
    if !rec["website"].to_s.empty? && rec["website"] !~ %r{\A(https?://)?[^\s.]+\.[^\s]{2,}\z}i
      e["website"] = "Geçerli bir web adresi girin."
    end
    [rec, e, bot]
  end

  class Inbox
    MAX = 5000
    def initialize(path) ; @path = path; @mutex = Mutex.new; end
    def all ; File.exist?(@path) ? JSON.parse(File.read(@path)) : []; end
    def unread ; all.count { |q| !q["read"] }; end
    def find(id) ; all.find { |q| q["id"] == id }; end

    def add(rec, ip)
      item = rec.merge("id" => SecureRandom.hex(8), "received" => Time.now.iso8601, "ip" => ip, "read" => false)
      change { |l| l.unshift(item); l.pop while l.size > MAX }
      item
    end

    def mark(id, read) ; change { |l| (q = l.find { |x| x["id"] == id }) && q["read"] = read }; end
    def delete(id) ; change { |l| l.reject! { |x| x["id"] == id } }; end

    def change
      @mutex.synchronize do
        l = all
        yield l
        FileUtils.mkdir_p(File.dirname(@path))
        tmp = "#{@path}.tmp"
        File.open(tmp, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(JSON.pretty_generate(l)) }
        File.rename(tmp, @path)
      end
    end
  end

  # SMTP ortam değişkenleri tanımlıysa yeni talebi e-postayla bildirir (yanıt beklemeden)
  #   SMTP_HOST, SMTP_PORT (587), SMTP_USER, SMTP_PASS, SMTP_FROM, NOTIFY_TO
  def notify(item, brand, log)
    host, to = ENV["SMTP_HOST"].to_s, ENV["NOTIFY_TO"].to_s
    return if host.empty? || to.empty?
    Thread.new do
      begin
        from = ENV["SMTP_FROM"].to_s.empty? ? ENV["SMTP_USER"].to_s : ENV["SMTP_FROM"].to_s
        lines = FIELDS.map { |k, f| "#{f[:label]}: #{item[k]}" unless item[k].to_s.empty? }.compact
        subject = "[#{brand}] #{item['form'] || 'Yeni talep'} — #{item['ad']}"
        safe = ->(s) { s.to_s.gsub(/[\r\n]+/, " ") } # başlık enjeksiyonunu önle
        msg = <<~MAIL
          From: #{safe[from]}
          To: #{safe[to]}
          Reply-To: #{safe[item['eposta']]}
          Subject: =?UTF-8?B?#{[safe[subject]].pack('m0')}?=
          MIME-Version: 1.0
          Content-Type: text/plain; charset=UTF-8
          Content-Transfer-Encoding: 8bit
          Date: #{Time.now.rfc2822}
          Message-ID: <#{item['id']}@#{host}>

          #{lines.join("\n")}

          Alındı: #{item['received']}
        MAIL
        smtp = Net::SMTP.new(host, (ENV["SMTP_PORT"] || 587).to_i)
        if ENV["SMTP_TLS"] == "0"
          smtp.disable_starttls if smtp.respond_to?(:disable_starttls) # net-smtp 0.4+ varsayılanı: STARTTLS otomatik
        elsif smtp.respond_to?(:enable_starttls_auto)
          smtp.enable_starttls_auto
        end
        smtp.open_timeout = 10
        smtp.read_timeout = 20
        user, pass = ENV["SMTP_USER"], ENV["SMTP_PASS"]
        if user.to_s.empty?
          smtp.start(host) { |s| s.send_message(msg, from, to.split(",").map(&:strip)) }
        else
          smtp.start(host, user, pass, :login) { |s| s.send_message(msg, from, to.split(",").map(&:strip)) }
        end
        log.call("e-posta bildirimi gönderildi: #{item['id']}")
      rescue StandardError => e
        log.call("e-posta bildirimi BAŞARISIZ (#{item['id']}): #{e.class}: #{e.message}")
      end
    end
  end
end
