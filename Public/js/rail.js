// The Now rail, above every page of the app. One stream a tab swaps in the rail the server
// renders each time an incident opens, recovers, is taken, escalated or closed; between
// two, the browser counts its clocks and burns its fuses. A hidden tab closes its stream,
// and the server sends the rail again when the tab comes back.

const two = (n) => String(n).padStart(2, "0");

// "03:13", or "1:04:15" past an hour, as the server writes it.
const elapsed = (since) => {
  const seconds = Math.max(0, Math.floor((Date.now() - since) / 1000));
  const hours = Math.floor(seconds / 3600);
  const rest = `${two(Math.floor((seconds % 3600) / 60))}:${two(seconds % 60)}`;
  return hours > 0 ? `${hours}:${rest}` : rest;
};

const utc = () => {
  const now = new Date();
  return `${two(now.getUTCHours())}:${two(now.getUTCMinutes())}:${two(now.getUTCSeconds())} UTC`;
};

const rail = () => document.getElementById("now-rail");

let source = null;
let live = true;

// The war room's ticket joins the page below it.
function markHere(element) {
  const here = location.pathname.match(/^\/incidents\/([0-9a-f-]{36})$/i)?.[1]?.toLowerCase();
  for (const link of element.querySelectorAll(".t-link[id^='rail-']")) {
    const isHere = here !== undefined && link.id.toLowerCase() === `rail-${here}`;
    link.closest(".ticket").classList.toggle("here", isHere);
    link.setAttribute("aria-current", isHere ? "page" : "false");
  }
}

// On a phone the tickets scroll sideways: bring the open war room's into view.
function showHere(element) {
  const list = element?.querySelector(".tickets");
  const here = list?.querySelector(".ticket.here");
  if (!list || !here || list.scrollWidth <= list.clientWidth) return;
  const offset = here.getBoundingClientRect().left - list.getBoundingClientRect().left;
  list.scrollLeft += offset - (list.clientWidth - here.offsetWidth) / 2;
}

function tick() {
  const element = rail();
  if (!element) return;
  for (const clock of element.querySelectorAll("[data-since]")) {
    clock.textContent = elapsed(Number(clock.dataset.since));
  }
  // The rail's fuses, and those of the page below it, such as the monitors list's.
  for (const fuse of document.querySelectorAll("[data-fuse-start]")) {
    const start = Number(fuse.dataset.fuseStart);
    const span = Number(fuse.dataset.fuseEnd) - start;
    const burnt = span > 0 ? (Date.now() - start) / span : 1;
    fuse.style.setProperty("--burnt", Math.min(1, Math.max(0, burnt)).toFixed(3));
  }
  const clock = element.querySelector("[data-utc]");
  if (clock) clock.textContent = utc();
  const state = element.querySelector("[data-live]");
  if (state) {
    state.textContent = live ? "Live" : "Reconnecting…";
    element.classList.toggle("offline", !live);
  }
}

// Swaps in the server's rail, keeping the focus where it was: on a ticket, or its Take.
function swap(html) {
  const current = rail();
  if (!current) return;
  const template = document.createElement("template");
  template.innerHTML = html.trim();
  const fresh = template.content.firstElementChild;
  if (!fresh) return;
  const focused = current.contains(document.activeElement) ? document.activeElement.id : null;
  current.replaceWith(fresh);
  markHere(fresh);
  showHere(fresh);
  tick();
  if (focused) document.getElementById(focused)?.focus({ preventScroll: true });
}

function open() {
  if (source || document.hidden || !rail()) return;
  source = new EventSource("/rail/stream");
  source.addEventListener("rail", (event) => {
    live = true;
    swap(event.data);
  });
  source.onopen = () => {
    live = true;
    tick();
  };
  // EventSource tries again on its own; the rail says so meanwhile.
  source.onerror = () => {
    live = false;
    tick();
  };
}

function close() {
  source?.close();
  source = null;
}

document.addEventListener("visibilitychange", () => (document.hidden ? close() : open()));
open();
showHere(rail());
tick();
setInterval(tick, 1000);
