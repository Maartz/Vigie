// swiftformat: disable unusedArguments

import Roost

/// The new and edit pages' form, also in the list's modals. A new monitor picks its type; CSS then shows the URL for an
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

    /// `live` sends the form to the page's `validate` and `save` events, as in a modal, and
    /// makes Cancel go back without loading a page.
    static func render(
        form: FormValues, action: String, method: String, submit: String, cancel: String, locked: Bool = false,
        id: String? = nil, live: Bool = false
    ) -> ESWLiveRender {
        let name = form[\Monitor.name]
        let kind = form[\Monitor.kind]
        let url = form[\Monitor.url]
        let period = form[\Monitor.periodMinutes]
        let webhook = form[\Monitor.webhookUrl]
        let publicName = form[\Monitor.publicName]
        // Shown unless the form says otherwise, as a new monitor is.
        let shown = form[\Monitor.onStatusPage].value != "false"
        let kinds = kinds
        let periods = periods
        let heartbeat = kind.value == "heartbeat"
        let events = live ? ["esw-submit": "save", "esw-change": "validate", "esw-debounce": "300"] : [:]
        return #live("""
        <.form action={action} method={method} id={id} class="form-stack" attributes={events}>
            <div class="field"><.input field={name} label="Name" placeholder="Marketing site" /></div>
            <div class="field" :if={!locked}><.select field={kind} label="Type" options={kinds} selected="http" /></div>
            <input :if={locked} type="hidden" name="kind" value={kind.value}>
            <input :if={locked && heartbeat} type="hidden" name="url" value="">
            <div :if={!locked || !heartbeat} class={locked ? "field" : "field http-only"}><.input field={url} label="URL" type="url" placeholder="https://example.com" /></div>
            <div :if={!locked || heartbeat} class={locked ? "field" : "field heartbeat-only"}><.select field={period} label="Expect a ping" options={periods} selected="60" /></div>
            <div class="field"><.input field={webhook} label="Slack or Discord webhook (optional)" type="url" placeholder="https://hooks.slack.com/services/…" /></div>
            <fieldset class="field status-choice">
                <legend>Public status page</legend>
                <div class="seg two">
                    <label><input type="radio" name="onStatusPage" value="true" checked={shown}>Show it</label>
                    <label><input type="radio" name="onStatusPage" value="false" checked={!shown}>Keep it internal</label>
                </div>
            </fieldset>
            <div class="field public-only"><.input field={publicName} label="Name customers read (optional)" hint="Leave empty to use the name above, such as “Checkout” for “checkout-api-eu”." maxLength={80} /></div>
            <div class="actions-row">
                <.button primary>{submit}</.button>
                <a :if={!live} class="btn" href={cancel}>Cancel</a>
                <a :if={live} class="btn" href={cancel} esw-patch>Cancel</a>
            </div>
        </.form>
        """)
    }
}
