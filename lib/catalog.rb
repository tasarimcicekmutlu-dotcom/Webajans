# Build (build.rb) ve yönetim paneli (server/) tarafından ortak kullanılan sabit listeler.

module Catalog
  # Proje kategorileri — sıra, Projelerimiz sayfasındaki filtre sırasıdır.
  CATEGORIES = {
    "kurumsal"  => "Kurumsal Firma",
    "cicekci"   => "Çiçekçi",
    "petshop"   => "Pet Shop",
    "restoran"  => "Restoran & Kafe",
    "eticaret"  => "E-Ticaret",
    "yazilim"   => "Özel Yazılım",
    "pazarlama" => "SEO & Reklam",
  }.freeze

  # Görsel yoksa proje kartında kullanılan renk teması
  THEMES = {
    "orange" => "Turuncu",
    "dark"   => "Koyu",
    "light"  => "Açık",
    "warm"   => "Sıcak (kahve-turuncu)",
  }.freeze

  # Hizmet kartlarında seçilebilecek ikonlar (build.rb → ICONS içinde tanımlı olmalı)
  SERVICE_ICONS = {
    "code" => "Kod", "building" => "Bina", "cart" => "Sepet", "search" => "Arama", "megaphone" => "Megafon",
    "wrench" => "Anahtar", "layers" => "Katmanlar", "globe" => "Dünya", "smartphone" => "Telefon",
    "chart" => "Grafik", "shield" => "Kalkan", "zap" => "Şimşek", "pen" => "Kalem", "database" => "Veritabanı",
    "target" => "Hedef", "users" => "Kullanıcılar", "layout" => "Sayfa düzeni", "server" => "Sunucu",
  }.freeze
end
