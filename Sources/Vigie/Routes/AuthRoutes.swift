import Roost

/// Registration and login, mounted under `/auth` in App.swift.
@RouteBuilder
func authRoutes() -> [Route] {
    GET("/register", RegistrationController.self, .new)
    POST("/register", RegistrationController.self, .create)
    GET("/login", SessionController.self, .new)
    POST("/login", SessionController.self, .create)
    DELETE("/logout", SessionController.self, .delete)
    // A forgotten password. Asking for links and trying tokens are rate-limited.
    GET("/reset", PasswordResetController.self, .new)
    GET("/reset/:token", PasswordResetController.self, .edit)
    scope("/", through: [rateLimit(max: 10, windowSeconds: 15 * 60, message: "Too many attempts. Try again in 15 minutes.", name: "password-reset")]) {
        POST("/reset", PasswordResetController.self, .create)
        POST("/reset/:token", PasswordResetController.self, .update)
    }
}