#!/usr/bin/env ruby
# Yönetici hesabını oluşturur veya parolayı sıfırlar (yalnızca bu bilgisayardaki terminalden).
#   ruby server/setup-admin.rb
# Hesap bilgileri data/admin.json dosyasında, parola PBKDF2-SHA256 özetiyle saklanır (parolanın kendisi saklanmaz).
require "io/console"
require_relative "lib/security"

root = File.expand_path("..", __dir__)
require_relative "../lib/paths"
data_dir = Paths::DATA # yerelde ./data, Render'da kalıcı disk
acct = Security::Account.new(File.join(data_dir, "admin.json"))

def ask(prompt, secret: false)
  print prompt
  v = secret ? $stdin.noecho(&:gets) : $stdin.gets
  puts if secret
  abort "\nİptal edildi." if v.nil?
  v.chomp
end

puts "\n  WebAjans — yönetici hesabı\n\n"
if acct.exists?
  puts "  Mevcut bir hesap var (#{acct.data['username']})."
  abort "  İptal edildi." unless ask("  Parolayı sıfırlamak / hesabı yeniden oluşturmak istiyor musunuz? (e/h): ").strip.downcase.start_with?("e")
end

user = ""
loop do
  user = ask("  Kullanıcı adı (3-32 karakter, harf/rakam/._-): ").strip
  break if user =~ /\A[\w.-]{3,32}\z/
  puts "  ✖ Geçersiz kullanıcı adı."
end
user_lc = user.downcase
abort "  ✖ 'admin', 'yonetici' gibi tahmin edilebilir adlar kullanmayın." if %w[admin administrator root yonetici webajans].include?(user_lc)

pw = ""
loop do
  pw = ask("  Parola (en az #{Security::MIN_PASSWORD} karakter): ", secret: true)
  probs = Security.password_problems(pw, user)
  if probs.empty?
    break if ask("  Parola (tekrar): ", secret: true) == pw
    puts "  ✖ Parolalar eşleşmiyor."
  else
    probs.each { |p| puts "  ✖ #{p}" }
  end
end

totp = nil
if ask("  İki adımlı doğrulama (Google/Microsoft Authenticator) şimdi açılsın mı? (e/h): ").strip.downcase.start_with?("e")
  totp = Security.new_totp_secret
  puts "\n  Authenticator uygulamasında “Kurulum anahtarı gir” seçeneğiyle şu anahtarı ekleyin (zaman tabanlı):"
  puts "\n      #{totp.scan(/.{1,4}/).join(' ')}\n\n"
  loop do
    code = ask("  Uygulamanın gösterdiği 6 haneli kod: ")
    break if Security.verify_totp(totp, code)
    puts "  ✖ Kod doğrulanamadı; bilgisayar ve telefon saatinin doğru olduğundan emin olun."
  end
end

acct.create(user, pw, totp_secret: totp)
puts "\n  ✔ Hesap oluşturuldu: #{File.join(data_dir, 'admin.json')} (yalnızca sizin okuyabileceğiniz izinlerle)"
puts "  Sunucu açıksa yeniden başlatmaya gerek yok. Giriş: http://localhost:8080/yonetim\n\n"
