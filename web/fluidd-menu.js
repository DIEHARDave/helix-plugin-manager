// Helix Plugins Manager: a "Printer plugins" button in Fluidd's side bar,
// above Settings, that opens the plugin page in a new tab. Fluidd has no file
// for links of your own (Mainsail has navi.json), so
// moonraker/components/helix_plugins_web.py adds this script to Fluidd's
// index.html on Zmod, DeltaKit and HydraKit. The button is a copy of Fluidd's Settings button, so it
// looks like the others. Settings has to stay the last one: Kiln OS's own
// button finds its place the same way. If Fluidd changes its side bar,
// nothing is added.
// This file may be distributed under the terms of the GNU GPLv3 license.
(() => {
  "use strict";
  const PAGE = "/server/helix_plugins/page", NAME = "Printer plugins";
  // mdi-puzzle, as in Mainsail's side bar
  const ICON = "M20.5,11H19V7C19,5.89 18.1,5 17,5H13V3.5A2.5,2.5 0 0,0 10.5,1A2.5,2.5 0 0,0 " +
    "8,3.5V5H4A2,2 0 0,0 2,7V10.8H3.5C5,10.8 6.2,12 6.2,13.5C6.2,15 5,16.2 3.5,16.2H2V20" +
    "A2,2 0 0,0 4,22H7.8V20.5C7.8,19 9,17.8 10.5,17.8C12,17.8 13.2,19 13.2,20.5V22H17A2,2 " +
    "0 0,0 19,20V16H20.5A2.5,2.5 0 0,0 23,13.5A2.5,2.5 0 0,0 20.5,11Z";
  let button = null;

  function add() {
    if (button && button.isConnected) return;
    const settings = document.querySelector(".nav-items > a:last-of-type");
    if (!settings) return;
    const copy = settings.cloneNode(true);      // without Fluidd's click handler
    const path = copy.querySelector("svg path"), title = copy.querySelector(".v-list-item__title");
    if (!path || !title) return;
    copy.classList.remove("v-list-item--active", "v-item--active", "active-nav-item", "secondary--text");
    for (const a of ["id", "aria-current", "aria-describedby"]) copy.removeAttribute(a);
    copy.href = PAGE;
    copy.target = "_blank";
    copy.rel = "noopener";
    copy.title = NAME;
    copy.dataset.hpm = "plugins";
    path.setAttribute("d", ICON);
    title.textContent = NAME;
    button = copy;
    settings.before(copy);
  }

  // Fluidd draws the side bar once it is connected, and again after a lost
  // connection.
  new MutationObserver(add).observe(document.documentElement, { childList: true, subtree: true });
  add();
})();
