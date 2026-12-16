import Roost

@RouteBuilder
func accountRoutes() -> [Route] {
    GET("/account", AccountController.self, .show)
    POST("/account/name", AccountController.self, .rename)
    POST("/account/password", AccountController.self, .password)
    scope("/", through: [rateLimit(
        max: AccountsContext.phoneCodesPerHour, windowSeconds: 60 * 60, by: .custom { $0.currentUser(User.self)?.id.uuidString },
        message: "Too many codes. Try again in an hour.", name: "phone-codes"
    )]) {
        POST("/account/phone", AccountController.self, .phone)
    }
    POST("/account/phone/confirm", AccountController.self, .confirmPhone)
    POST("/account/phone/remove", AccountController.self, .removePhone)
}
