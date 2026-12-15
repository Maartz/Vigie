import Roost

/// The pages of a logged-in member, mounted behind `requireAuth()` in App.swift.
@RouteBuilder
func appRoutes() -> [Route] {
    // Before the live list: `resources` serves /monitors/new, which `live` would take for an id.
    resources("/monitors", MonitorController.self)
    live("/monitors", MonitorsLive(), title: "Monitors")
    // Before `/monitors/:id`, which would take "archived" for an id.
    GET("/monitors/archived", ArchivedController.self, .index)
    live("/monitors/:id", MonitorLive(), title: "Monitor")
    live("/incidents/:id", IncidentLive(), title: "Incident")
    POST("/incidents/:id/take", IncidentController.self, .take)
    GET("/incidents/:id/postmortem", IncidentController.self, .postmortem)
    GET("/incidents/:id/postmortem.md", IncidentController.self, .markdown)
    POST("/incidents/:id/impact", IncidentController.self, .impact)
    POST("/incidents/:id/follow-ups", IncidentController.self, .addFollowUp)
    POST("/incidents/:id/follow-ups/:followUp", IncidentController.self, .toggleFollowUp)
    GET("/audit", AuditController.self, .moved)
    GET("/reports", ReportController.self, .index)
    GET("/reports/:month", ReportController.self, .show)
    // The organization's tabs: three of one live page, and the audit log.
    live("/organization", OrganizationLive(), title: "Organization")
    live("/organization/escalation", OrganizationLive(), title: "Organization")
    live("/organization/tokens", OrganizationLive(), title: "Organization")
    live("/organization/audit", AuditLive(), title: "Audit log")
    GET("/organization/audit/export.csv", AuditController.self, .export)
    POST("/organizations", OrganizationController.self, .create)
    POST("/invitations/:token", InvitationController.self, .accept)
    POST("/organizations/:id/current", OrganizationController.self, .select)
    GET(RailController.streamPath, RailController.self, .stream)

    if Roost.env != .prod {
        GET("/dev/texts", DevTextsController.self, .index)
        POST("/dev/texts/reply", DevTextsController.self, .reply)
    }
}
