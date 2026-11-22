"use strict";
(() => {
    const root = document.documentElement;
    const candidate = document.querySelector("[data-theme-switch]");
    if (!(candidate instanceof HTMLButtonElement))
        return;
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
    document.addEventListener("keydown", (event) => {
        if (event.key === "Escape")
            document.querySelectorAll("details.menu[open]").forEach((menu) => {
                menu.removeAttribute("open");
                const control = menu.querySelector("summary");
                if (control)
                    control.focus();
            });
    });
})();
