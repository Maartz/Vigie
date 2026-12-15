import Chart from "https://cdn.jsdelivr.net/npm/chart.js@4.5.0/auto/+esm";
import { registerHooks } from "/_live/assets/esw-live.js";

const time = (ms, options) => new Date(ms).toLocaleTimeString([], options);

const LatencyChart = {
  mounted() {
    const accent = getComputedStyle(this.el).getPropertyValue("--accent").trim();
    this.chart = new Chart(this.el.querySelector("canvas"), {
      type: "line",
      data: { datasets: [{ data: [], borderColor: accent, borderWidth: 2, pointRadius: 0, spanGaps: 5 * 60 * 1000 }] },
      options: {
        animation: false,
        maintainAspectRatio: false,
        interaction: { mode: "nearest", axis: "x", intersect: false },
        plugins: {
          legend: { display: false },
          tooltip: {
            callbacks: {
              title: ([item]) => time(item.parsed.x),
              label: ({ parsed }) => (parsed.y === null ? "Down" : `5 min peak: ${parsed.y} ms`),
            },
          },
        },
        scales: {
          x: { type: "linear", ticks: { maxTicksLimit: 6, callback: (ms) => time(ms, { hour: "2-digit", minute: "2-digit" }) } },
          y: { beginAtZero: true, ticks: { callback: (ms) => `${ms} ms` } },
        },
      },
    });
    this.updated();
  },
  updated() {
    const { points, since, monitor } = this.el.dataset;
    // Keep the line during a refresh, never across a change of monitor.
    if (!points && this.monitor === monitor) return;
    this.monitor = monitor;
    const series = this.chart.data.datasets[0];
    series.data = JSON.parse(points || "[]");
    // A new monitor can have several checks and still only one five-minute point.
    series.pointRadius = series.data.length <= 12 ? 2 : 0;
    this.chart.options.scales.x.min = Number(since) || Date.now() - 86400000;
    this.chart.options.scales.x.max = Date.now();
    this.chart.update("none");
  },
  destroyed() {
    this.chart.destroy();
  },
};

const Modal = {
  mounted() {
    this.el.addEventListener("close", () => this.pushEvent("close-modal", {}));
    this.updated();
  },
  updated() {
    if (!this.el.open) this.el.showModal();
  }
}
/// A token's secret, shown once. Copy puts it on the clipboard, and copying it by hand
/// counts too. Closing the modal before that (Done, the cross, Escape, a click outside)
/// keeps it open once, with a warning; the second try closes it. The element is
/// esw-ignore, so the live page's renders leave the warning and the labels alone.
const TokenSecret = {
  mounted() {
    this.copied = false;
    this.warned = false;
    this.dialog = this.el.closest("dialog");
    this.code = this.el.querySelector(".token-secret");
    this.secret = this.code.textContent.trim();
    this.button = this.el.querySelector(".copy-secret");
    this.label = this.el.querySelector(".copy-label");
    this.warning = this.el.querySelector(".secret-warning");
    this.done = this.el.querySelector(".secret-done");
    this.button.addEventListener("click", () => this.copy());
    this.onCopy = () => {
      if (String(document.getSelection()).includes(this.secret)) this.markCopied();
    };
    document.addEventListener("copy", this.onCopy);
    // In the capture phase, so it runs before ESW's listener on the live root.
    this.onClick = (event) => {
      const link = event.target instanceof Element ? event.target.closest("a[esw-patch]") : null;
      if (link && this.hold()) {
        event.preventDefault();
        event.stopPropagation();
      }
    };
    this.dialog?.addEventListener("click", this.onClick, true);
    this.onCancel = (event) => {
      if (this.hold()) event.preventDefault();
    };
    this.dialog?.addEventListener("cancel", this.onCancel);
    this.onUnload = (event) => {
      if (this.copied) return;
      event.preventDefault();
      event.returnValue = "";
    };
    window.addEventListener("beforeunload", this.onUnload);
  },
  /// Whether the modal stays open: only the first close before a copy.
  hold() {
    if (this.copied || this.warned) return false;
    this.warned = true;
    this.warning.hidden = false;
    this.done.textContent = "Close without copying";
    this.done.classList.replace("primary", "danger");
    this.button.focus();
    return true;
  },
  async copy() {
    try {
      await navigator.clipboard.writeText(this.secret);
      this.markCopied();
    } catch {
      // No clipboard here, such as a page served over plain HTTP: select it for a copy by hand.
      getSelection().selectAllChildren(this.code);
      this.label.textContent = "Selected: copy it";
    }
  },
  markCopied() {
    this.copied = true;
    this.warning.hidden = true;
    this.label.textContent = "Copied";
    this.button.classList.add("copied");
    this.done.textContent = "Done";
    this.done.classList.replace("danger", "primary");
  },
  destroyed() {
    this.dialog?.removeEventListener("click", this.onClick, true);
    this.dialog?.removeEventListener("cancel", this.onCancel);
    document.removeEventListener("copy", this.onCopy);
    window.removeEventListener("beforeunload", this.onUnload);
  },
};

// phoenix.js, loaded on the first room so that other pages, and the other hooks if the
// CDN is unreachable, don't depend on it. Roost speaks its protocol but doesn't serve it.
const phoenix = () => import("https://cdn.jsdelivr.net/npm/phoenix@1.7.14/+esm");

// One socket for the page, which IncidentChannel's rooms share.
let socket;

/// "ada.lovelace@acme.test" → "AL".
const initials = (email) =>
  email.split("@")[0].split(/[._+-]/).filter(Boolean).slice(0, 2).map((part) => part[0].toUpperCase()).join("") || "?";

const capitalized = (word) => word.charAt(0).toUpperCase() + word.slice(1);

/// Who has the room open, drawn from phoenix.js's Presence. The server never renders
/// inside this element (esw-ignore), so the live page's updates leave it alone.
const Presence = {
  async mounted() {
    const status = this.el.querySelector(".presence-status");
    let Socket, PhoenixPresence;
    try {
      ({ Socket, Presence: PhoenixPresence } = await phoenix());
    } catch {
      status.textContent = "Can't show who's here";
      return;
    }
    if (this.gone) return;
    socket ??= new Socket("/socket");
    socket.connect();
    this.channel = socket.channel(this.el.dataset.topic, {});
    const presence = new PhoenixPresence(this.channel);
    // Two tabs of one person are one key: draw its first meta.
    presence.onSync(() => this.draw(presence.list((_key, { metas }) => metas[0])));
    this.channel.join().receive("error", () => {
      status.textContent = "Can't show who's here";
    });
  },
  draw(people) {
    this.el.querySelector(".presence-status").textContent = people.length === 1 ? "1 here now" : `${people.length} here now`;
    this.el.querySelector(".avatars").replaceChildren(...people.map(({ email, name, role, external, ...meta }) => {
      const label = `${name ?? email}, ${capitalized(role)}${external ? ", external" : ""}`;
      const item = document.createElement("li");
      item.className = `avatar ${role}`;
      item.title = label;
      const badge = document.createElement("span");
      badge.className = "initials";
      badge.setAttribute("aria-hidden", "true");
      badge.textContent = meta.initials ?? initials(email);
      const roleLabel = document.createElement("span");
      roleLabel.className = "avatar-role";
      roleLabel.textContent = capitalized(role) + (external ? " · External" : "");
      const full = document.createElement("span");
      full.className = "visually-hidden";
      full.textContent = label;
      item.append(badge, roleLabel, full);
      return item;
    }));
  },
  destroyed() {
    this.gone = true;
    this.channel?.leave();
  },
};

// Times in the reader's zone. The server writes them in UTC, with the instant in
// `datetime`; `data-local` says "time" for the clock alone, or "datetime" for the day too.
const LocalTime = {
  mounted() {
    this.updated();
  },
  updated() {
    for (const element of this.el.querySelectorAll("time[data-local]")) {
      const date = new Date(element.dateTime);
      element.textContent = element.dataset.local === "time"
        ? date.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
        : date.toLocaleString([], { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" });
      element.title = date.toLocaleString();
    }
  },
};

// The war room's clocks, each second: how long it has been down, the time now, and how
// long until Vigie alerts the admins. The server writes the same text, as of its render.
const two = (value) => String(value).padStart(2, "0");

const RoomClock = {
  mounted() {
    this.tick();
    this.timer = setInterval(() => this.tick(), 1000);
  },
  updated() {
    this.tick();
  },
  tick() {
    const now = Date.now();
    for (const clock of this.el.querySelectorAll("[data-clock-since]")) {
      const seconds = Math.max(0, Math.floor((now - Number(clock.dataset.clockSince)) / 1000));
      const hours = Math.floor(seconds / 3600);
      const rest = `${two(Math.floor((seconds % 3600) / 60))}:${two(seconds % 60)}`;
      clock.textContent = hours > 0 ? `${hours}:${rest}` : rest;
    }
    for (const clock of this.el.querySelectorAll("[data-now]")) {
      clock.textContent = time(now, { hour: "2-digit", minute: "2-digit", second: "2-digit" });
    }
    for (const left of this.el.querySelectorAll("[data-until]")) {
      const minutes = Math.ceil((Number(left.dataset.until) - now) / 60_000);
      const soon = left.dataset.format === "in" ? "any moment" : "Any moment";
      left.textContent = minutes > 0 ? (left.dataset.format === "in" ? `in ${minutes} min` : `${minutes} min left`) : soon;
    }
  },
  destroyed() {
    clearInterval(this.timer);
  },
};

// A <details> keeps the state its reader gave it. The server's HTML never says `open`, so
// each patch would close it again (FRICTIONS #76).
const KeepOpen = {
  mounted() {
    this.open = this.el.open;
    this.el.querySelector(":scope > summary")?.addEventListener("click", () => {
      this.open = !this.el.open;
    });
    this.el.addEventListener("toggle", () => {
      if (this.el.open !== this.open) this.el.open = this.open;
    });
  },
};

// On a phone the list's names open the monitor's page, not its peek: a modal over a long
// list is a page that can't scroll back. In the capture phase, before ESW's patch.
const PhonePages = {
  mounted() {
    this.phone = matchMedia("(max-width: 760px)");
    this.onClick = (event) => {
      const link = event.target instanceof Element ? event.target.closest("a[data-page]") : null;
      if (!link || !this.phone.matches || event.metaKey || event.ctrlKey || event.shiftKey) return;
      event.preventDefault();
      event.stopPropagation();
      location.assign(link.dataset.page);
    };
    this.el.addEventListener("click", this.onClick, true);
  },
  destroyed() {
    this.el.removeEventListener("click", this.onClick, true);
  },
};

registerHooks({ KeepOpen, LatencyChart, LocalTime, Modal, PhonePages, Presence, RoomClock, TokenSecret });

