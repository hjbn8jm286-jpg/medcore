"use strict";
(() => {
    const root = document.documentElement;
    const candidate = document.querySelector("[data-theme-switch]");
    if (candidate instanceof HTMLButtonElement) {
        const button = candidate;
        const media = window.matchMedia("(prefers-color-scheme: dark)");
        let preference = "system";
        try {
            preference = localStorage.getItem("medcore-theme") || "system";
        }
        catch { }
        const modes = ["system", "light", "dark"];
        function apply() {
            root.dataset.theme =
                preference === "system" ? (media.matches ? "dark" : "light") : preference;
            const language = root.lang.startsWith("zh");
            const labels = language
                ? ["跟随系统", "浅色", "深色"]
                : ["System", "Light", "Dark"];
            const name = labels[modes.indexOf(preference)];
            button.setAttribute("aria-label", (language ? "切换主题，当前为" : "Switch appearance, currently ") + name);
            button.title = button.getAttribute("aria-label") || "";
        }
        if (!modes.includes(preference))
            preference = "system";
        apply();
        button.hidden = false;
        button.addEventListener("click", () => {
            preference = modes[(modes.indexOf(preference) + 1) % modes.length];
            try {
                localStorage.setItem("medcore-theme", preference);
            }
            catch { }
            apply();
        });
        media.addEventListener("change", apply);
    }

    document.addEventListener("keydown", (event) => {
        if (event.key === "Escape")
            document.querySelectorAll("details.menu[open]").forEach((menu) => {
                menu.removeAttribute("open");
                const control = menu.querySelector("summary");
                if (control)
                    control.focus();
            });
    });

    // OS-aware primary CTA on hero (enhances default Mac download link for Windows/Linux/iPad visitors)
    const osCta = document.querySelector("[data-os-cta]");
    if (osCta instanceof HTMLAnchorElement) {
        const ua = navigator.userAgent || "";
        const isZh = root.lang.startsWith("zh");
        const prefix = isZh ? "/zh" : "/en";
        const isIPad = /iPad/.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
        const isWindows = /Windows/i.test(ua);
        const isLinux = /Linux/i.test(ua) && !/Android/i.test(ua);
        if (isIPad) {
            osCta.removeAttribute("download");
            osCta.href = prefix + "/download#ipad";
            osCta.innerHTML = (isZh ? "获取 iPad 版（TestFlight）" : "Get MedCore for iPad (TestFlight)") + ' <span aria-hidden="true">→</span>';
        } else if (isWindows) {
            osCta.removeAttribute("download");
            osCta.href = prefix + "/download#windows";
            osCta.innerHTML = (isZh ? "下载 Windows 版" : "Download for Windows") + ' <span aria-hidden="true">↓</span>';
        } else if (isLinux) {
            osCta.removeAttribute("download");
            osCta.href = prefix + "/download#linux";
            osCta.innerHTML = (isZh ? "下载 Linux 版" : "Download for Linux") + ' <span aria-hidden="true">↓</span>';
        }
    }

    // Preserve UTM attribution across navigation & checkout links (100% session-local, zero third-party cookies)
    try {
        const params = new URLSearchParams(window.location.search);
        const utmKeys = ["utm_source", "utm_medium", "utm_campaign", "utm_content"];
        const stored = {};
        let found = false;
        utmKeys.forEach((k) => {
            const v = params.get(k);
            if (v && v.length <= 120) {
                stored[k] = v;
                found = true;
            }
        });
        if (found) {
            sessionStorage.setItem("medcore_utm", JSON.stringify(stored));
        }
        const raw = sessionStorage.getItem("medcore_utm");
        if (raw) {
            const utm = JSON.parse(raw);
            document.querySelectorAll('a[href^="https://api.getmedcore.com/billing"]').forEach((link) => {
                if (!(link instanceof HTMLAnchorElement)) return;
                const u = new URL(link.href);
                utmKeys.forEach((k) => {
                    if (utm[k] && !u.searchParams.has(k)) u.searchParams.set(k, utm[k]);
                });
                link.href = u.toString();
            });
        }
    } catch { }
})();
document.querySelectorAll("[data-gallery]").forEach((gallery) => {
    const film = gallery.querySelector("[data-film]");
    const links = Array.from(gallery.querySelectorAll("[data-step]"));
    if (!film || !links.length)
        return;
    function markCurrent(index) {
        links.forEach((link, position) => {
            if (position === index)
                link.setAttribute("aria-current", "step");
            else
                link.removeAttribute("aria-current");
        });
    }
    const showActiveStep = () => {
        const index = Math.round(film.scrollLeft / Math.max(film.clientWidth, 1));
        markCurrent(index);
    };
    film.addEventListener("scroll", showActiveStep, { passive: true });
    new ResizeObserver(showActiveStep).observe(film);
    links.forEach((link, index) => {
        link.addEventListener("click", (event) => {
            if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)
                return;
            event.preventDefault();
            film.scrollLeft = index * film.clientWidth;
            markCurrent(index);
        });
    });
    showActiveStep();
});
