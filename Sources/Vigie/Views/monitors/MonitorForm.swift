// swiftformat: disable unusedArguments

import Roost

struct MonitorForm: ESWComponent {
    static func render(form: FormValues, action: String, method: String, submit: String, cancel: String) -> ESWLiveRender {
        let name = form[\Monitor.name]
        let url = form[\Monitor.url]
        let webhook = form[\Monitor.webhookUrl]
        return #live("""
        <.form action={action} method={method} class="form-stack">
            <div class="field"><.input field={name} label="Name" placeholder="Marketing site" /></div>
            <div class="field"><.input field={url} label="URL" type="url" placeholder="https://example.com" /></div>
            <div class="field"><.input field={webhook} label="Slack or Discord webhook (optional)" type="url" placeholder="https://hooks.slack.com/services/…" /></div>
            <div class="actions-row">
                <.button primary>{submit}</.button>
                <a class="btn" href={cancel}>Cancel</a>
            </div>
        </.form>
        """)
    }
    }
