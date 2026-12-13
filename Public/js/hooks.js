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
registerHooks({ LatencyChart, Modal });

