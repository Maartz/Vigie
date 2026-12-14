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
              label: ({ parsed }) => (parsed.y === null ? "Down" : `${parsed.y} ms`),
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
    this.chart.data.datasets[0].data = JSON.parse(this.el.dataset.points);
    this.chart.options.scales.x.min = Number(this.el.dataset.since);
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
    this.el.querySelector(".avatars").replaceChildren(...people.map(({ email, role, external }) => {
      const label = `${email}, ${capitalized(role)}${external ? ", external" : ""}`;
      const item = document.createElement("li");
      item.className = `avatar ${role}`;
      item.title = label;
      const badge = document.createElement("span");
      badge.className = "initials";
      badge.setAttribute("aria-hidden", "true");
      badge.textContent = initials(email);
      const name = document.createElement("span");
      name.className = "avatar-role";
      name.textContent = capitalized(role) + (external ? " · External" : "");
      const full = document.createElement("span");
      full.className = "visually-hidden";
      full.textContent = label;
      item.append(badge, name, full);
      return item;
    }));
  },
  destroyed() {
    this.gone = true;
    this.channel?.leave();
  },
};

registerHooks({ LatencyChart, Modal, Presence });

