// Dark/light theme switch. Dark is the default; the choice is kept in localStorage.
// Loaded as a classic script in <head> so the theme is set before the first paint.

(() => {
  const KEY = "notes-graph-theme";
  const root = document.documentElement;

  const ICONS = {
    // Shown in dark mode: switch to light.
    dark: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>',
    // Shown in light mode: switch to dark.
    light: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/></svg>',
  };

  const saved = () => { try { return localStorage.getItem(KEY); } catch { return null; } };
  const store = (theme) => { try { localStorage.setItem(KEY, theme); } catch { /* private mode */ } };

  function apply(theme) {
    root.dataset.theme = theme;
    const button = document.getElementById("theme-toggle");
    if (!button) return;
    button.innerHTML = ICONS[theme];
    button.title = theme === "dark" ? "Светлая тема" : "Тёмная тема";
  }

  apply(saved() === "light" ? "light" : "dark");

  document.addEventListener("DOMContentLoaded", () => {
    apply(root.dataset.theme);
    document.getElementById("theme-toggle").addEventListener("click", () => {
      const next = root.dataset.theme === "dark" ? "light" : "dark";
      store(next);
      apply(next);
    });
  });
})();
