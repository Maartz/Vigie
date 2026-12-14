import Roost

/// What anyone reaches without logging in.
@RouteBuilder
func publicRoutes() -> [Route] {
    // Anyone with the link reads the invitation; joining needs to be logged in.
    GET("/invitations/:token", InvitationController.self, .show)
    live("/status/:id", StatusLive(), title: "Status")
    // What a status-update email links to: confirming, or unsubscribing.
    GET("/subscriptions/:token", SubscriptionController.self, .show)
    POST("/subscriptions/:token", SubscriptionController.self, .confirm)
    DELETE("/subscriptions/:token", SubscriptionController.self, .unsubscribe)
    GET("/", PageController.self, .home)
    GET("/health", HealthController.self, .show)
    GET("/ping/:token", UptimeController.self, .ping)
    GET("/badge/:id", UptimeController.self, .badge)
}
