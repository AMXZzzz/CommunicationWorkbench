"use strict";
(() => {
  const root = document.documentElement;
  const setting = "CommunicationWorkbench.theme";
  const transparency = "CommunicationWorkbench.wallpaperTransparency";
  const night = "CommunicationWorkbench.wallpaperDarkLocked";
  function applyShade() {
    let percent = 59, locked = false;
    try {
      const saved = Number(localStorage.getItem(transparency) ?? 59);
      if (saved >= 0 && saved <= 100) percent = saved;
      locked = localStorage.getItem(night) === "true";
    } catch {}
    // Same two-stop gradient as WorkbenchTheme.wallpaperShade.
    function shade(original, dark) {
      const value = percent <= 59 ? original * percent / 59 : 1 - (1-original) * (100-percent) / 41;
      return 100 * (locked ? 1 - (1-value) * (1-dark) / (1-original) : value) + "%";
    }
    root.style.setProperty("--shade-left",shade(.73,.88));
    root.style.setProperty("--shade-right",shade(.45,.80));
    root.dataset.transparency = percent;
    root.toggleAttribute("data-night",locked);
    document.dispatchEvent(new Event("appearancechange"));
  }
  window.setWallpaperOptions = (percent, locked) => {
    try {
      if (percent == null) localStorage.removeItem(transparency);
      else localStorage.setItem(transparency,percent);
      localStorage.setItem(night,locked);
    } catch {}
    applyShade();
  };
  let current = "dark";
  try { current = localStorage.getItem(setting) || current; } catch {}

  function apply(id) {
    const palette = workbenchPalette(id);
    root.toggleAttribute("data-blend-surfaces", !!root.dataset.theme && workbenchPalette(current).dark === palette.dark);
    current = palette.id;
    root.dataset.theme = current;
    root.toggleAttribute("data-styled-frames", palette.corner !== undefined);
    root.style.setProperty("--frame-radius", (palette.corner ?? 6) + "px");
    root.style.setProperty("--frame-width", (palette.stroke || 1) + "px");
    root.style.setProperty("--ui-font", palette.typeface ? palette.typeface + ', "Microsoft YaHei", monospace' : 'system-ui, "Microsoft YaHei", sans-serif');
    root.style.setProperty("--heading-font", palette.headingFace ? palette.headingFace + ', serif' : 'var(--ui-font)');
    root.toggleAttribute("data-wallpaper", !!palette.wallpaper);
    if (palette.wallpaper) root.style.setProperty("--wallpaper", 'url("' + palette.wallpaper + '")');
    else root.style.removeProperty("--wallpaper");
    root.style.colorScheme = palette.dark ? "dark" : "light";
    root.toggleAttribute("data-light", !palette.dark);
    for (const role of ["navInk","navMuted","navActive","navAccent","navLine"])
      root.style.removeProperty("--"+role);
    for (const [role, value] of Object.entries(palette)) {
      if (typeof value === "string" && value.startsWith("#"))
        root.style.setProperty("--" + role, value);
    }
    const picker = document.getElementById("themePicker");
    if (picker) picker.value = current;
    applyShade();
  }
  apply(current);
  document.addEventListener("DOMContentLoaded", () => {
    const picker = document.getElementById("themePicker");
    for (const family of workbenchThemeGroups) {
      const group = document.createElement("optgroup");
      group.label = family.name;
      for (const palette of family.choices) group.append(new Option(palette.name, palette.id));
      picker.append(group);
    }
    picker.value = current;
    picker.onchange = () => {
      apply(picker.value);
      try { localStorage.setItem(setting, current); } catch {}
    };
  });
  window.addEventListener("storage", event => {
    if (event.key === setting || event.key === null) apply(event.newValue || "dark");
    if (event.key === transparency || event.key === night) applyShade();
  });
})();
