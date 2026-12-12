"use strict";
(() => {
  const root = document.documentElement;
  const setting = "CommunicationWorkbench.theme";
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
    for (const [role, value] of Object.entries(palette)) {
      if (typeof value === "string" && value.startsWith("#"))
        root.style.setProperty("--" + role, value);
    }
    const picker = document.getElementById("themePicker");
    if (picker) picker.value = current;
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
  });
})();
