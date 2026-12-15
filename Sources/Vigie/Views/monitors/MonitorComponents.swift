// swiftformat: disable unusedArguments

import Roost

/// A dialog over the page. The `Modal` hook in `Public/js/hooks.js` opens it as a modal;
/// its close link takes the modal out of the URL, and `expand` opens the same thing as a
/// full page. A click outside closes it too, where the browser supports `closedby`. Keep `id` the same for every modal of a page, so that going from one to the
/// next keeps it open.
struct Modal: ESWComponent {
    static func render(
        id: String, title: String, close: String, expand: String? = nil, wide: Bool = false, content: ESWLiveRender = .empty
    ) -> ESWLiveRender {
        let classes = wide ? "modal wide" : "modal"
        let titleId = "\(id)-title"
        let expandPath = expand ?? ""
        let canExpand = expand != nil
        return #live("""
        <dialog class={classes} id={id} esw-hook="Modal" closedby="any" aria-labelledby={titleId}>
            <header class="modal-header">
                <h2 id={titleId}>{title}</h2>
                <a :if={canExpand} class="btn icon" href={expandPath} esw-navigate aria-label="Open full page" title="Open full page"><.icon name="expand" /></a>
                <a class="btn icon" href={close} esw-patch aria-label="Close" title="Close"><.icon name="x" /></a>
            </header>
            {content}
        </dialog>
        """)
    }
}

/// What a monitor is doing: its last check, its latency or deadline, its certificate, its age.
struct MonitorFacts: ESWComponent {
    static func render(page: MonitorShowView) -> ESWLiveRender {
        let monitor = page.monitor
        let certificateClass = page.certificateSoon ? "soon" : ""
        return #live("""
        <dl class="facts">
            <div><dt>{monitor.isHeartbeat ? "Last ping" : "Last check"}</dt><dd>{page.lastChecked}</dd></div>
            <div :if={page.failure != nil}><dt>Failing with</dt><dd class="mono failure">{page.failure ?? ""}</dd></div>
            <div :if={!monitor.isHeartbeat && page.failure == nil}><dt>Latency</dt><dd class="mono">{page.latency}</dd></div>
            <div :if={monitor.isHeartbeat}><dt>Down after</dt><dd>{page.lateAfter} of silence</dd></div>
            <div :if={page.hasCertificate}><dt>Certificate</dt><dd class={certificateClass}>{page.certificateStatus}<span class="fact-note" :if={!page.certificateDate.isEmpty}>{page.certificateDate}</span></dd></div>
            <div><dt>Watching since</dt><dd>{page.watchingSince}</dd></div>
        </dl>
        """)
    }
}

/// The form that archives a monitor, with its reason, in a modal of the page.
struct ArchiveForm: ESWComponent {
    static func render(form: FormValues, cancel: String) -> ESWLiveRender {
        let refusals = form.errors.modelErrors
        return #live("""
        <form class="form-stack" method="post" esw-submit="archive">
            <p class="form-error" role="alert" :for={message in refusals} :key={message}>{message}</p>
            <p class="muted">Vigie stops checking it, and it leaves the list. Its checks, incidents and page stay.</p>
            <div class="field"><.textarea field={form["reason"]} label="Reason" hint="Kept in the audit log." rows={2} /></div>
            <div class="modal-actions">
                <a class="btn" href={cancel} esw-patch>Cancel</a>
                <button class="btn danger" type="submit">Archive</button>
            </div>
        </form>
        """)
    }
}

/// A monitor's card over the list: what its page shows first. Those who manage monitors
/// can edit or archive it.
struct MonitorPeek: ESWComponent {
    static func render(page: MonitorShowView, manage: Bool = false) -> ESWLiveRender {
        let monitor = page.monitor
        let incidents = Array(page.incidents.prefix(5))
        let editPath = "/monitors?edit=\(monitor.id)"
        let archivePath = "/monitors?archive=\(monitor.id)"
        let controls = manage && !monitor.isArchived
        return #live("""
        <div class="peek">
            <div class="peek-summary">
                <p class="mono">{monitor.target}</p>
                <.status-pill status={monitor.lastStatus} />
            </div>
            <div :if={page.openIncident != nil} class={page.incidentAlertClass} role="status">
                <span class={page.incidentGlyph} aria-hidden="true"></span>
                <p><strong>{page.incidentHeadline}</strong> {page.incidentNote}</p>
                <a class="btn primary" href={page.warRoomPath}>Open the war room</a>
            </div>
            <.monitor-facts page={page} />
            <section :if={!monitor.isHeartbeat}>
                <div class="card-header">
                    <h3>Latency, last 24 h</h3>
                    <span class="muted mono">{page.latencySummary}</span>
                </div>
                <.latency-chart latency={page.latencyHistory} monitor={monitor.id} />
            </section>
            <section :if={monitor.isHeartbeat}>
                <h3>Ping it from your cron job</h3>
                <code>{page.pingCommand}</code>
            </section>
            <section>
                <h3>Recent incidents</h3>
                <p class="muted" :if={incidents.isEmpty}>No outage since you started watching.</p>
                <ul class="incidents" :if={!incidents.isEmpty}>
                    <li :for={incident in incidents} :key={incident.id}>
                        <a href={page.roomPath(incident)}>{page.started(incident)}</a>
                        <span class={page.closureClass(incident)}>{page.closure(incident)}</span>
                        <span class={incident.endedAt == nil ? "mono ongoing" : "mono"}>{page.lasted(incident)}</span>
                    </li>
                </ul>
            </section>
            <div class="modal-actions" :if={controls}>
                <a class="btn danger" href={archivePath} esw-patch>Archive</a>
                <a class="btn primary" href={editPath} esw-patch>Edit</a>
            </div>
        </div>
        """)
    }
}
