# Yönetim paneli güvenliği: parola özeti, oturumlar, CSRF, giriş sınırlama, TOTP (2 adımlı doğrulama)
require "openssl"
require "securerandom"
require "json"
require "base64"
require "fileutils"
require "time"

module Security
  PBKDF2_ITER = 310_000         # OWASP 2023 önerisi (PBKDF2-HMAC-SHA256)
  MIN_PASSWORD = 12

  module_function

  # ---- Sabit zamanlı karşılaştırma ----
  def secure_compare(a, b)
    a = a.to_s.b; b = b.to_s.b
    return false unless a.bytesize == b.bytesize
    r = 0
    a.bytes.zip(b.bytes) { |x, y| r |= x ^ y }
    r.zero?
  end

  # ---- Parola ----
  def hash_password(password, salt: SecureRandom.random_bytes(16), iterations: PBKDF2_ITER)
    dk = OpenSSL::KDF.pbkdf2_hmac(password.to_s, salt: salt, iterations: iterations, length: 32, hash: "sha256")
    { "algo" => "pbkdf2-sha256", "iterations" => iterations, "salt" => Base64.strict_encode64(salt), "hash" => Base64.strict_encode64(dk) }
  end

  def verify_password(password, rec)
    return false unless rec && rec["salt"] && rec["hash"]
    calc = hash_password(password, salt: Base64.strict_decode64(rec["salt"]), iterations: rec["iterations"].to_i)
    secure_compare(calc["hash"], rec["hash"])
  end

  # Bilinmeyen kullanıcı adında da aynı süreyi harcamak için (kullanıcı adı tahmini zorlaşır)
  DUMMY = hash_password("yok-sayilan-parola", iterations: PBKDF2_ITER)

  def password_problems(pw, username = nil)
    p = []
    p << "En az #{MIN_PASSWORD} karakter olmalı." if pw.to_s.length < MIN_PASSWORD
    p << "Kullanıcı adını içermemeli." if username && !username.empty? && pw.to_s.downcase.include?(username.downcase)
    classes = [/[a-zçğıöşü]/, /[A-ZÇĞİÖŞÜ]/, /\d/, /[^\p{L}\d]/].count { |re| pw.to_s =~ re }
    p << "Küçük harf, büyük harf, rakam ve sembolden en az üçünü içermeli." if classes < 3
    p << "Çok yaygın bir parola." if %w[password parola123 123456789012 qwertyuiop12 sifre1234567 webajans1234].include?(pw.to_s.downcase)
    p
  end

  # ---- TOTP (RFC 6238, Google Authenticator / Microsoft Authenticator uyumlu) ----
  B32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
  def base32_encode(bytes)
    bits = bytes.unpack1("B*")
    bits.scan(/.{1,5}/).map { |c| B32[c.ljust(5, "0").to_i(2)] }.join
  end

  def base32_decode(str)
    bits = str.to_s.upcase.delete("= ").chars.map { |c| (B32.index(c) || raise(ArgumentError, "geçersiz base32")).to_s(2).rjust(5, "0") }.join
    [bits[0, bits.length - bits.length % 8]].pack("B*")
  end

  def new_totp_secret ; base32_encode(SecureRandom.random_bytes(20)); end

  def totp(secret, step)
    key = base32_decode(secret)
    h = OpenSSL::HMAC.digest("SHA1", key, [step].pack("Q>"))
    o = h.bytes[-1] & 0x0f
    code = ((h.bytes[o] & 0x7f) << 24 | h.bytes[o + 1] << 16 | h.bytes[o + 2] << 8 | h.bytes[o + 3]) % 1_000_000
    format("%06d", code)
  end

  # Geçerliyse kullanılan zaman adımını döndürür (tekrar kullanımı engellemek için), değilse nil
  def verify_totp(secret, code, last_step: nil, now: Time.now.to_i)
    code = code.to_s.gsub(/\s/, "")
    return nil unless code =~ /\A\d{6}\z/
    cur = now / 30
    (-1..1).each do |d|
      st = cur + d
      next if last_step && st <= last_step
      return st if secure_compare(totp(secret, st), code)
    end
    nil
  end

  # ---- Yönetici hesabı (data/admin.json, yalnızca sahibi okuyabilir) ----
  class Account
    attr_reader :path
    def initialize(path) ; @path = path; @mutex = Mutex.new; end
    def exists? ; File.exist?(@path); end
    def data ; exists? ? JSON.parse(File.read(@path)) : nil; end

    def write(d)
      @mutex.synchronize do
        FileUtils.mkdir_p(File.dirname(@path))
        tmp = "#{@path}.tmp"
        File.open(tmp, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(JSON.pretty_generate(d)) }
        File.rename(tmp, @path)
        File.chmod(0o600, @path)
      end
    end

    def create(username, password, totp_secret: nil)
      d = { "username" => username, "password" => Security.hash_password(password), "created" => Time.now.utc.iso8601,
            "passwordChanged" => Time.now.utc.iso8601 }
      d["totp"] = { "secret" => totp_secret, "lastStep" => 0 } if totp_secret
      write(d)
    end

    def update
      d = data
      yield d
      write(d)
    end
  end

  # ---- Oturumlar (sunucu tarafında; tarayıcıya yalnızca rastgele bir anahtar gider) ----
  class Sessions
    IDLE = 30 * 60          # 30 dk hareketsizlikte oturum düşer
    ABSOLUTE = 8 * 60 * 60  # en fazla 8 saat
    def initialize ; @s = {}; @mutex = Mutex.new; end

    def digest(token) ; OpenSSL::Digest::SHA256.hexdigest(token.to_s); end

    def create(user, ip, ua)
      token = SecureRandom.urlsafe_base64(32)
      now = Time.now.to_i
      @mutex.synchronize do
        prune
        @s[digest(token)] = { user: user, ip: ip, ua: ua.to_s[0, 200], created: now, seen: now, csrf: SecureRandom.urlsafe_base64(32), flash: nil }
      end
      token
    end

    def get(token)
      return nil if token.to_s.empty?
      @mutex.synchronize do
        k = digest(token)
        s = @s[k] or return nil
        now = Time.now.to_i
        if now - s[:seen] > IDLE || now - s[:created] > ABSOLUTE
          @s.delete(k)
          return nil
        end
        s[:seen] = now
        s
      end
    end

    def destroy(token) ; @mutex.synchronize { @s.delete(digest(token)) }; end
    def destroy_all ; @mutex.synchronize { @s.clear }; end
    def count ; @mutex.synchronize { prune; @s.size }; end

    private

    def prune
      now = Time.now.to_i
      @s.delete_if { |_, s| now - s[:seen] > IDLE || now - s[:created] > ABSOLUTE }
    end
  end

  # ---- Kayan pencereli sayaç (giriş denemeleri, form gönderimleri) ----
  class RateLimiter
    def initialize(limit:, window:) ; @limit = limit; @window = window; @h = Hash.new { |h, k| h[k] = [] }; @mutex = Mutex.new; end

    def hits(key)
      @mutex.synchronize { trim(key); @h[key].size }
    end

    def blocked?(key) ; hits(key) >= @limit; end

    def add(key)
      @mutex.synchronize { trim(key); @h[key] << Time.now.to_f; @h[key].size }
    end

    def reset(key) ; @mutex.synchronize { @h.delete(key) }; end

    def retry_after(key)
      @mutex.synchronize { trim(key); @h[key].empty? ? 0 : (@window - (Time.now.to_f - @h[key].first)).ceil }
    end

    private

    def trim(key)
      cutoff = Time.now.to_f - @window
      @h[key].reject! { |t| t < cutoff }
      @h.delete(key) if @h[key].empty?
    end
  end
end
