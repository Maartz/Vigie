import Roost

/// The REST API, version 1: a bearer token on every request, 60 requests a minute per
/// token. `API.browserPlugs()` already spares it CSRF and asks for JSON.
@RouteBuilder
func apiRoutes() -> [Route] {
    scope("/api/v1", through: [API.authenticate(), API.limit()]) {
        GET("/monitors", APIMonitorController.self, .index)
        GET("/monitors/:id", APIMonitorController.self, .show)
        POST("/monitors/:id/maintenance", APIMonitorController.self, .maintenance)
        DELETE("/maintenance/:id", APIMonitorController.self, .endMaintenance)
        GET("/incidents", APIIncidentController.self, .index)
        GET("/incidents/:id", APIIncidentController.self, .show)
    }
    // Last: any other path under /api/ gets a JSON 404, token or not.
    GET("/api/*", APIController.self, .missing)
    POST("/api/*", APIController.self, .missing)
    PUT("/api/*", APIController.self, .missing)
    PATCH("/api/*", APIController.self, .missing)
    DELETE("/api/*", APIController.self, .missing)
}
