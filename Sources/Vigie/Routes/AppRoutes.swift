import Roost

/// The pages of a logged-in member, mounted behind `requireAuth()` in App.swift.
@RouteBuilder
func appRoutes() -> [Route] {
    // Before the live list: `resources` serves /monitors/new, which `live` would take for an id.
    resources("/monitors", MonitorController.self)
    live("/monitors", MonitorsLive(), title: "Monitors")
    live("/monitors/:id", MonitorLive(), title: "Monitor")
    live("/incidents/:id", IncidentLive(), title: "Incident")
    POST("/incidents/:id/take", IncidentController.self, .take)
    GET("/incidents/:id/postmortem", IncidentController.self, .postmortem)
    GET("/incidents/:id/postmortem.md", IncidentController.self, .markdown)
    live("/audit", AuditLive(), title: "Audit Log")
    GET("/audit/export.csv", AuditController.self, .export)
    GET("/reports", ReportController.self, .index)
    GET("/reports/:month", ReportController.self, .show)
    live("/organization", OrganizationLive(), title: "Organization")
    POST("/organizations", OrganizationController.self, .create)
    POST("/invitations/:token", InvitationController.self, .accept)
    POST("/organizations/:id/current", OrganizationController.self, .select)
    GET(RailController.streamPath, RailController.self, .stream)
}
