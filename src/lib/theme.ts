/**
 * Light/dark theme (PRD section 6). The root <head> runs a tiny inline script
 * that applies the stored theme before paint to avoid a flash; these helpers
 * keep React in sync with that same source of truth.
 */

export type Theme = "light" | "dark";

export const THEME_STORAGE_KEY = "zythuna-theme";

export function readStoredTheme(): Theme {
  if (typeof window === "undefined") return "light";
  try {
    return window.localStorage.getItem(THEME_STORAGE_KEY) === "dark"
      ? "dark"
      : "light";
  } catch {
    return "light";
  }
}

export function applyTheme(theme: Theme) {
  if (typeof document === "undefined") return;
  document.documentElement.classList.toggle("dark", theme === "dark");
  document.documentElement.style.colorScheme = theme;
  try {
    window.localStorage.setItem(THEME_STORAGE_KEY, theme);
  } catch {
    /* storage can be blocked; the class still applies for this session */
  }
}

/** Inline, pre-paint snippet injected in the document <head>. */
export const THEME_INIT_SCRIPT = `try{var t=localStorage.getItem('${THEME_STORAGE_KEY}');if(t==='dark'){document.documentElement.classList.add('dark');document.documentElement.style.colorScheme='dark';}}catch(e){}`;
