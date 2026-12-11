/* Yönetim paneli: silme onayı ve karakter sayacı (satır içi betik yok — CSP uyumlu) */
(() => {
  "use strict";
  document.querySelectorAll("form[data-confirm]").forEach((f) => {
    f.addEventListener("submit", (e) => {
      if (!window.confirm(f.dataset.confirm)) e.preventDefault();
    });
  });
  document.querySelectorAll(".field[data-count]").forEach((wrap) => {
    const input = wrap.querySelector("input, textarea");
    if (!input) return;
    const max = Number(wrap.dataset.count);
    const out = document.createElement("small");
    out.className = "counter";
    out.setAttribute("aria-live", "polite");
    wrap.appendChild(out);
    const upd = () => {
      const n = input.value.length;
      out.textContent = `${n} / ${max}`;
      out.classList.toggle("over", n > max * 0.95);
    };
    input.addEventListener("input", upd);
    upd();
  });
})();
