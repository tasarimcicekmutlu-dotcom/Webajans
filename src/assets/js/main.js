/* =========================================================
   WebAjans — Etkileşimler
   İletişim ayarları <body data-*> özniteliklerinden okunur;
   bu değerler build sırasında site.config.json dosyasından gelir.
   ========================================================= */
(() => {
  "use strict";

  const $ = (s, c = document) => c.querySelector(s);
  const $$ = (s, c = document) => Array.from(c.querySelectorAll(s));
  const body = document.body;
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  const CFG = {
    wa: (body.dataset.waNumber || "").replace(/\D/g, ""),
    waMsg: body.dataset.waMsg || "Merhaba, bilgi almak istiyorum.",
    endpoint: body.dataset.formEndpoint || "",
    brand: body.dataset.brand || "",
    ga4: /^G-[A-Z0-9]{4,15}$/.test(body.dataset.ga4 || "") ? body.dataset.ga4 : "",
  };
  const waReady = /^\d{10,15}$/.test(CFG.wa);
  const waUrl = (text) => `https://wa.me/${CFG.wa}?text=${encodeURIComponent(text)}`;

  /* ---------- Bildirim ---------- */
  let toastEl, toastTimer;
  const toast = (msg) => {
    if (!toastEl) {
      toastEl = document.createElement("div");
      toastEl.className = "toast";
      toastEl.setAttribute("role", "status");
      toastEl.setAttribute("aria-live", "polite");
      body.appendChild(toastEl);
    }
    toastEl.textContent = msg;
    requestAnimationFrame(() => toastEl.classList.add("show"));
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toastEl.classList.remove("show"), 5000);
  };

  /* ---------- Google Analytics 4 (yalnızca ziyaretçi onay verirse yüklenir) ---------- */
  if (CFG.ga4) {
    const KEY = "wa_consent_analytics";
    let gaLoaded = false;
    const loadGA = () => {
      if (gaLoaded) return;
      gaLoaded = true;
      window.dataLayer = window.dataLayer || [];
      window.gtag = function () { window.dataLayer.push(arguments); };
      window.gtag("consent", "default", { ad_storage: "denied", ad_user_data: "denied", ad_personalization: "denied", analytics_storage: "granted" });
      window.gtag("js", new Date());
      window.gtag("config", CFG.ga4);
      const s = document.createElement("script");
      s.async = true;
      s.src = `https://www.googletagmanager.com/gtag/js?id=${encodeURIComponent(CFG.ga4)}`;
      document.head.appendChild(s);
    };
    let bar = null;
    const closeBar = () => { if (bar) { bar.hidden = true; bar.parentNode.removeChild(bar); bar = null; } };
    const store = (v) => { try { localStorage.setItem(KEY, v); } catch (e) { /* gizli mod */ } };
    const showBar = () => {
      if (bar) return;
      bar = document.createElement("div");
      bar.className = "consent-bar";
      bar.setAttribute("role", "dialog");
      bar.setAttribute("aria-label", "Çerez tercihleri");
      bar.innerHTML = '<p>Sitemizi geliştirmek için ziyaretçi istatistiklerini (Google Analytics) yalnızca onayınızla kullanıyoruz. Ayrıntılar: <a href="/kvkk.html">KVKK Aydınlatma Metni</a>.</p><div class="btn-row"><button type="button" class="btn btn-primary" data-c="1">Kabul Et</button><button type="button" class="btn btn-ghost" data-c="0">Reddet</button></div>';
      bar.addEventListener("click", (e) => {
        const b = e.target.closest("[data-c]");
        if (!b) return;
        const ok = b.dataset.c === "1";
        store(ok ? "granted" : "denied");
        closeBar();
        if (ok) loadGA();
        else if (gaLoaded) {
          window.gtag("consent", "update", { analytics_storage: "denied" });
          toast("Tercihiniz kaydedildi. Değişikliğin tam olarak uygulanması için sayfayı yenileyin.");
        }
      });
      body.appendChild(bar);
    };
    let saved = null;
    try { saved = localStorage.getItem(KEY); } catch (e) { /* yok say */ }
    if (saved === "granted") loadGA();
    else if (saved !== "denied") showBar();
    $$("[data-consent-open]").forEach((b) => b.addEventListener("click", showBar));
  }

  /* ---------- WhatsApp bağlantıları ---------- */
  $$("a[data-wa]").forEach((a) => {
    if (waReady) {
      a.href = waUrl(a.dataset.wa || CFG.waMsg);
      a.target = "_blank";
      a.rel = "noopener noreferrer";
    } else {
      a.href = "#";
      a.addEventListener("click", (e) => {
        e.preventDefault();
        toast("WhatsApp numarası henüz tanımlanmadı (site.config.json → contact.whatsappNumber).");
      });
    }
  });

  /* Yer tutucu bilgi içeren bağlantılar (telefon, e-posta vb.) */
  $$("a[data-placeholder]").forEach((a) => {
    a.addEventListener("click", (e) => {
      e.preventDefault();
      toast(`${a.dataset.placeholder} henüz tanımlanmadı (site.config.json).`);
    });
  });

  /* ---------- Header, ilerleme çubuğu, yukarı çık ---------- */
  const header = $(".header");
  const progress = $(".progress");
  const toTop = $(".to-top");
  let ticking = false;
  const onScroll = () => {
    const y = window.scrollY;
    header && header.classList.toggle("scrolled", y > 30);
    toTop && toTop.classList.toggle("show", y > 700);
    if (progress) {
      const h = document.documentElement.scrollHeight - window.innerHeight;
      progress.style.transform = `scaleX(${h > 0 ? Math.min(y / h, 1) : 0})`;
    }
    ticking = false;
  };
  window.addEventListener("scroll", () => {
    if (!ticking) { requestAnimationFrame(onScroll); ticking = true; }
  }, { passive: true });
  onScroll();
  toTop && toTop.addEventListener("click", () => window.scrollTo({ top: 0, behavior: reduceMotion ? "auto" : "smooth" }));

  /* ---------- Mobil menü ---------- */
  const toggle = $(".menu-toggle");
  const nav = $("#nav");
  const mq = window.matchMedia("(max-width: 960px)");
  const isOpen = () => body.classList.contains("menu-open");
  const setMenu = (open) => {
    body.classList.toggle("menu-open", open);
    if (toggle) {
      toggle.setAttribute("aria-expanded", String(open));
      toggle.setAttribute("aria-label", open ? "Menüyü kapat" : "Menüyü aç");
    }
    if (open) {
      const first = nav && $("a", nav);
      first && setTimeout(() => first.focus({ preventScroll: true }), 150);
    }
  };
  toggle && toggle.addEventListener("click", () => setMenu(!isOpen()));
  nav && $$("a", nav).forEach((a) => a.addEventListener("click", () => setMenu(false)));
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && isOpen()) { setMenu(false); toggle && toggle.focus(); }
    // Menü açıkken klavye odağını menü içinde tut
    if (e.key === "Tab" && isOpen() && nav) {
      const items = [toggle, ...$$("a", nav)].filter(Boolean);
      const first = items[0], last = items[items.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    }
  });
  mq.addEventListener ? mq.addEventListener("change", (e) => { if (!e.matches) setMenu(false); })
                      : mq.addListener((e) => { if (!e.matches) setMenu(false); });

  /* ---------- Hizmetler açılır menüsü ---------- */
  $$(".nav-item").forEach((item) => {
    const btn = $(".dd-toggle", item);
    if (!btn) return;
    btn.addEventListener("click", (e) => {
      e.stopPropagation();
      const open = item.classList.toggle("open");
      btn.setAttribute("aria-expanded", String(open));
    });
    item.addEventListener("keydown", (e) => {
      if (e.key === "Escape" && item.classList.contains("open")) {
        item.classList.remove("open");
        btn.setAttribute("aria-expanded", "false");
        btn.focus();
      }
    });
    document.addEventListener("click", (e) => {
      if (!item.contains(e.target)) {
        item.classList.remove("open");
        btn.setAttribute("aria-expanded", "false");
      }
    });
  });

  /* ---------- Görünür alana girince tetiklenen işler ----------
     IntersectionObserver'a ek olarak kaydırma konumu da kontrol edilir; böylece
     IO'nun çalışmadığı veya geciktiği tarayıcılarda (ör. bazı uygulama içi
     tarayıcılar) içerik hiçbir zaman gizli kalmaz. */
  const watchers = [];
  const watch = (els, onEnter, opts) => {
    if (!els.length) return;
    const pending = new Set(els);
    let io = null;
    const fire = (el) => {
      if (!pending.has(el)) return;
      pending.delete(el);
      io && io.unobserve(el);
      onEnter(el);
    };
    if ("IntersectionObserver" in window) {
      io = new IntersectionObserver((entries) => entries.forEach((en) => { if (en.isIntersecting) fire(en.target); }), opts);
      els.forEach((el) => io.observe(el));
    }
    watchers.push(() => {
      if (!pending.size) return;
      const vh = window.innerHeight;
      pending.forEach((el) => {
        const r = el.getBoundingClientRect();
        if ((r.width || r.height) && r.top < vh - 20 && r.bottom > 0) fire(el);
      });
    });
  };
  let watchTick = false;
  const checkWatchers = () => {
    if (watchTick) return;
    watchTick = true;
    requestAnimationFrame(() => { watchTick = false; watchers.forEach((fn) => fn()); });
  };

  /* ---------- Scroll ile ortaya çıkma ---------- */
  const revealEls = $$(".reveal");
  if (reduceMotion) revealEls.forEach((el) => el.classList.add("in-view"));
  else watch(revealEls, (el) => el.classList.add("in-view"), { threshold: 0.1, rootMargin: "0px 0px -40px 0px" });

  /* ---------- Sayaç animasyonu (yalnızca sayısal değerler) ---------- */
  const fmt = (n, d) => n.toLocaleString("tr-TR", { minimumFractionDigits: d, maximumFractionDigits: d });
  const animateCount = (el) => {
    const raw = el.dataset.count;
    const target = parseFloat(raw);
    if (!isFinite(target)) return;
    const d = (raw.split(".")[1] || "").length;
    if (reduceMotion) { el.textContent = fmt(target, d); return; }
    const start = performance.now();
    const step = (now) => {
      const p = Math.min((now - start) / 1800, 1);
      el.textContent = fmt(target * (1 - Math.pow(1 - p, 4)), d);
      if (p < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  };
  const counters = $$("[data-count]");
  if (reduceMotion) counters.forEach(animateCount);
  else {
    counters.forEach((c) => { c.textContent = "0"; });
    watch(counters, animateCount, { threshold: 0.6 });
  }

  window.addEventListener("scroll", checkWatchers, { passive: true });
  window.addEventListener("resize", checkWatchers);
  window.addEventListener("load", checkWatchers);
  checkWatchers();

  /* ---------- Kartlarda imleci takip eden ışık ---------- */
  if (window.matchMedia("(hover: hover) and (pointer: fine)").matches) {
    $$(".card").forEach((card) => {
      card.addEventListener("pointermove", (e) => {
        const r = card.getBoundingClientRect();
        card.style.setProperty("--mx", `${e.clientX - r.left}px`);
        card.style.setProperty("--my", `${e.clientY - r.top}px`);
      });
    });
  }

  /* ---------- Proje filtresi ---------- */
  const filterBtns = $$(".filter-btn");
  filterBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      const f = btn.dataset.filter;
      filterBtns.forEach((b) => {
        b.classList.toggle("active", b === btn);
        b.setAttribute("aria-pressed", String(b === btn));
      });
      let visible = 0;
      $$(".project-card[data-cat]").forEach((card) => {
        const show = f === "all" || card.dataset.cat.split(" ").includes(f);
        card.classList.toggle("hide", !show);
        if (show) visible++;
      });
      const empty = $(".filter-empty");
      if (empty) empty.hidden = visible > 0;
    });
  });

  /* ---------- URL'deki ?hizmet= parametresini formda seç ---------- */
  const preset = new URLSearchParams(location.search).get("hizmet");
  if (preset) {
    $$("select[name='hizmet']").forEach((sel) => {
      if (Array.from(sel.options).some((o) => o.value === preset)) sel.value = preset;
    });
  }

  /* ---------- Formlar ---------- */
  const RULES = {
    email: /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/,
    // Türkiye: 5XX..., 0 5XX..., +90 5XX... ve sabit hatlar (2XX, 3XX, 4XX)
    phone: /^(?:\+?90|0)?[2-5]\d{9}$/,
    name: /^[\p{L}][\p{L}\s.'-]{1,79}$/u,
  };

  const validateField = (field) => {
    const wrap = field.closest(".field, .consent");
    if (!wrap) return true;
    const isBox = field.type === "checkbox";
    const v = isBox ? field.checked : field.value.trim();
    let msg = "";

    if (field.required && !v) {
      msg = isBox ? "Devam etmek için onay vermeniz gerekiyor."
          : field.tagName === "SELECT" ? "Lütfen bir seçim yapın."
          : "Bu alan zorunludur.";
    } else if (v && !isBox) {
      if (field.type === "email" && !RULES.email.test(v)) msg = "Geçerli bir e-posta adresi girin (örn. ad@firma.com).";
      else if (field.type === "tel" && !RULES.phone.test(v.replace(/[\s()-]/g, ""))) msg = "Geçerli bir telefon numarası girin (örn. 05XX XXX XX XX).";
      else if (field.name === "ad" && !RULES.name.test(v)) msg = "Lütfen adınızı ve soyadınızı yazın.";
      else if (field.type === "url" && !/^(https?:\/\/)?[^\s.]+\.[^\s]{2,}$/i.test(v)) msg = "Geçerli bir web adresi girin.";
      else if (field.minLength > 0 && v.length < field.minLength) msg = `En az ${field.minLength} karakter yazın.`;
    }

    wrap.classList.toggle("error", !!msg);
    field.setAttribute("aria-invalid", String(!!msg));
    const m = $(".msg", wrap);
    if (m) m.textContent = msg;
    return !msg;
  };

  $$("form.js-form").forEach((form, fi) => {
    const status = $(".form-status", form);
    const submit = $("button[type='submit']", form);
    const fields = $$("input, select, textarea", form).filter((f) => !f.closest(".hp-field"));
    const startedAt = Date.now();

    // Hata mesajlarını alanlara bağla (ekran okuyucular için)
    fields.forEach((f, i) => {
      const wrap = f.closest(".field, .consent");
      const m = wrap && $(".msg", wrap);
      if (m) {
        m.id = m.id || `f${fi}-msg-${i}`;
        const ids = (f.getAttribute("aria-describedby") || "").split(" ").filter(Boolean);
        if (!ids.includes(m.id)) ids.push(m.id);
        f.setAttribute("aria-describedby", ids.join(" "));
      }
      f.addEventListener("blur", () => { if (f.value || f.type === "checkbox") validateField(f); });
      f.addEventListener(f.type === "checkbox" || f.tagName === "SELECT" ? "change" : "input", () => {
        const w = f.closest(".field, .consent");
        if (w && w.classList.contains("error")) validateField(f);
      });
    });

    const showStatus = (type, text) => {
      if (!status) return;
      status.className = `form-status show ${type}`;
      status.textContent = text;
    };

    form.addEventListener("submit", async (e) => {
      e.preventDefault();

      const results = fields.map(validateField);
      if (!results.every(Boolean)) {
        const firstBad = fields[results.indexOf(false)];
        firstBad && firstBad.focus();
        showStatus("err", "Lütfen işaretli alanları kontrol edin.");
        return;
      }

      // Bot koruması: gizli alan doluysa veya geçerli form 3 sn'den kısa sürede gönderildiyse sessizce yok say
      const hp = $(".hp-field input", form);
      if ((hp && hp.value) || Date.now() - startedAt < 3000) {
        showStatus("ok", "Teşekkürler, talebiniz alındı.");
        form.reset();
        return;
      }

      const data = {};
      fields.forEach((f) => {
        if (f.type === "checkbox") data[f.name] = f.checked ? "Evet" : "Hayır";
        else if (f.tagName === "SELECT") data[f.name] = f.value ? f.selectedOptions[0].text : "";
        else data[f.name] = f.value.trim().slice(0, 2000);
      });
      data.sayfa = document.title;
      data.form = form.dataset.title || "Web Sitesi Talebi";
      data._hp = hp ? hp.value : "";
      data._sure = Date.now() - startedAt;

      submit && (submit.disabled = true);

      // 1) Sunucu uç noktası tanımlıysa (ör. Formspree, kendi API'niz) oraya gönder
      if (CFG.endpoint) {
        try {
          const res = await fetch(CFG.endpoint, {
            method: "POST",
            headers: { "Content-Type": "application/json", Accept: "application/json" },
            body: JSON.stringify(data),
          });
          let out = {};
          try { out = await res.json(); } catch (x) { /* JSON olmayan yanıt */ }
          if (res.status === 422 && out.errors) {
            // Sunucu tarafı doğrulama: hatalı alanları işaretle
            let first = null;
            Object.keys(out.errors).forEach((name) => {
              const f = form.elements[name];
              const wrap = f && f.closest && f.closest(".field, .consent");
              if (!wrap) return;
              wrap.classList.add("error");
              f.setAttribute("aria-invalid", "true");
              const m = $(".msg", wrap);
              if (m) m.textContent = out.errors[name];
              first = first || f;
            });
            if (first) first.focus();
            showStatus("err", "Lütfen işaretli alanları kontrol edin.");
            return;
          }
          if (res.status === 429) {
            showStatus("err", "Kısa sürede çok fazla gönderim yapıldı. Lütfen birkaç dakika sonra tekrar deneyin veya telefon / WhatsApp ile ulaşın.");
            return;
          }
          if (!res.ok) throw new Error(String(res.status));
          showStatus("ok", "Teşekkürler! Talebiniz bize ulaştı. En kısa sürede sizinle iletişime geçeceğiz.");
          form.reset();
        } catch (err) {
          showStatus("err", "Gönderim sırasında bir sorun oluştu. Lütfen tekrar deneyin veya telefon / WhatsApp ile ulaşın.");
        } finally {
          setTimeout(() => submit && (submit.disabled = false), 4000);
        }
        return;
      }

      // 2) Aksi halde WhatsApp mesajı olarak hazırla
      if (!waReady) {
        showStatus("err", "Form gönderim yöntemi henüz ayarlanmadı (site.config.json → contact.whatsappNumber veya form.endpoint).");
        submit && (submit.disabled = false);
        return;
      }
      const labels = { ad: "Ad Soyad", telefon: "Telefon", eposta: "E-posta", firma: "Firma", website: "Mevcut site", hizmet: "Hizmet", butce: "Bütçe", zaman: "Başlangıç", mesaj: "Mesaj" };
      const lines = [`*${form.dataset.title || "Web Sitesi Talebi"}${CFG.brand ? " — " + CFG.brand : ""}*`, ""];
      Object.keys(labels).forEach((k) => { if (data[k]) lines.push(`${labels[k]}: ${data[k]}`); });
      window.open(waUrl(lines.join("\n")), "_blank", "noopener");
      showStatus("ok", "Talebiniz WhatsApp mesajı olarak hazırlandı. Açılan pencerede mesajı göndermeniz yeterli.");
      form.reset();
      setTimeout(() => submit && (submit.disabled = false), 4000);
    });
  });
})();
