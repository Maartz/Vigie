// swiftformat: disable unusedArguments

import Roost

/// The new and edit pages' form. A new monitor picks its type; CSS then shows the URL for an
/// HTTP check or the period for a heartbeat. An existing monitor keeps its type (`locked`).
/// Every form sends `kind` and `url`, even hidden: `Permitted` rejects a missing field that
/// isn't optional (FRICTIONS #49).
struct MonitorForm: ESWComponent {
    static let kinds = [(value: "http", label: "HTTP check"), (value: "heartbeat", label: "Heartbeat (cron job)")]

    static var periods: [(value: String, label: String)] {
        Monitor.periods.map { minutes in
            let label = switch minutes {
            case 1: "Every minute"
            case ..<60: "Every \(minutes) min"
            case 60: "Every hour"
            case ..<1440: "Every \(minutes / 60) h"
            default: "Every day"
            }
            return (String(minutes), label)
        }
    }

    static func render(form: FormValues, action: String, method: String, submit: String, cancel: String, locked: Bool = false) -> ESWLiveRender {
        let name = form[\Monitor.name]
        let kind = form[\Monitor.kind]
        let url = form[\Monitor.url]
        let period = form[\Monitor.periodMinutes]
        let webhook = form[\Monitor.webhookUrl]
        let kinds = kinds
        let periods = periods
        let heartbeat = kind.value == "heartbeat"
        return #live("""
        <.form action={action} method={method} class="form-stack">
            <div class="field"><.input field={name} label="Name" placeholder="Marketing site" /></div>
            <div class="field" :if={!locked}><.select field={kind} label="Type" options={kinds} selected="http" /></div>
            <input :if={locked} type="hidden" name="kind" value={kind.value}>
            <input :if={locked && heartbeat} type="hidden" name="url" value="">
            <div :if={!locked || !heartbeat} class={locked ? "field" : "field http-only"}><.input field={url} label="URL" type="url" placeholder="https://example.com" /></div>
            <div :if={!locked || heartbeat} class={locked ? "field" : "field heartbeat-only"}><.select field={period} label="Expect a ping" options={periods} selected="60" /></div>
            <div class="field"><.input field={webhook} label="Slack or Discord webhook (optional)" type="url" placeholder="https://hooks.slack.com/services/…" /></div>
            <div class="actions-row">
                <.button primary>{submit}</.button>
                <a class="btn" href={cancel}>Cancel</a>
            </div>
        </.form>
        """)
    }
}
