# Her sayfayı mobil / tablet / masaüstü boyutlarında baştan sona kaydırır ve şunları kontrol eder:
#   - kaydırınca ortaya çıkan (.reveal) içeriklerin hepsi görünür hale geliyor mu
#   - sayaçlar son değerine ulaşıyor mu
#   - yatay taşma (sağa kayan sayfa) var mı
#
# Not: headless Chrome "sanal zaman" modunda animasyon karesi (requestAnimationFrame)
# üretmediği için test sırasında rAF, zamanlayıcı tabanlı bir sürümle değiştirilir.
# Kullanım (yerel sunucu açıkken): ruby tools/check-layout.rb
require "tmpdir"
require "json"
require "json"

ROOT   = File.expand_path("..", __dir__)
DIST   = File.join(ROOT, "dist")
BASE   = ENV["BASE"] || "http://127.0.0.1:8080"
CHROME = ENV["CHROME"] || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SIZES  = { "mobil" => "390,844", "tablet" => "820,1180", "masaüstü" => "1440,900" }

SHIM = "<script>window.requestAnimationFrame=function(cb){return setTimeout(function(){cb(performance.now())},16)};</script>"
PROBE = <<~JS
  <script>
  (async () => {
    const w = (ms) => new Promise((r) => setTimeout(r, ms));
    await w(300);
    const H = document.documentElement.scrollHeight;
    for (let y = 0; y <= H; y += 400) { scrollTo({ top: y, behavior: "instant" }); dispatchEvent(new Event("scroll")); await w(150); }
    await w(2200);
    const all = [...document.querySelectorAll(".reveal")].filter((e) => e.getClientRects().length);
    const hid = all.filter((e) => !e.classList.contains("in-view"));
    const cnt = [...document.querySelectorAll("[data-count]")].filter((e) => e.textContent !== e.dataset.count).length;
    const over = document.documentElement.scrollWidth > innerWidth + 1;
    const pre = document.createElement("pre"); pre.id = "res";
    pre.textContent = JSON.stringify({ hidden: hid.length, total: all.length, counters: cnt, overflow: over,
      sample: hid.slice(0, 3).map((e) => e.tagName + "." + e.className) });
    document.body.appendChild(pre);
  })();
  </script>
JS

fail = false
Dir[File.join(DIST, "*.html")].sort.each do |file|
  name = File.basename(file)
  next if name.start_with?("__")
  html = File.read(file).sub('<meta charset="UTF-8">') { '<meta charset="UTF-8">' + SHIM }.sub("</body>") { PROBE + "</body>" }
  tmp = File.join(DIST, "__layout.html")
  File.write(tmp, html)
  results = SIZES.map do |label, size|
    Dir.mktmpdir do |profile|
      out = IO.popen([CHROME, "--headless=new", "--disable-gpu", "--user-data-dir=#{profile}", "--window-size=#{size}",
                      "--virtual-time-budget=30000", "--dump-dom", "#{BASE}/__layout.html"], err: File::NULL, &:read)
      raw = out[%r{<pre id="res">(.*?)</pre>}m, 1]
      next [label, nil] unless raw
      [label, (JSON.parse(raw.gsub("&quot;", '"')) rescue nil)]
    end
  end
  File.delete(tmp)
  line = results.map do |label, r|
    if r.nil?
      fail = true; "#{label}: ölçülemedi"
    elsif r["hidden"] > 0 || r["counters"] > 0 || r["overflow"]
      fail = true
      "#{label}: ✖ görünmez #{r['hidden']}/#{r['total']}#{r['counters'] > 0 ? ", sayaç #{r['counters']}" : ''}#{r['overflow'] ? ', YATAY TAŞMA' : ''} #{r['sample'].join(' ')}"
    else
      "#{label} ✔"
    end
  end
  puts "#{fail && line.any? { |l| l.include?('✖') || l.include?('ölçülemedi') } ? '✖' : '✔'} #{name.ljust(38)} #{line.join(' · ')}"
end
exit(fail ? 1 : 0)
