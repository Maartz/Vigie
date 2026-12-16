import Roost

/// The emails about a password: the reset link, and the notice that it changed.
enum PasswordMail {
    static var from: String { MailSender.named("Vigie") }

    static func reset(for user: User, token: String) -> Email {
        let link = (try? Roost.url("/auth/reset/\(token)")) ?? "/auth/reset/\(token)"
        return Email(to: user.email, from: from, subject: "Choose a new Vigie password", body: """
        Someone asked to reset the password of your Vigie account, \(user.email). Choose a new one:
        \(link)

        The link works once, for an hour. If you didn't ask, ignore this email: your password stays as it is.
        """)
    }

    /// Sent after any change, so that someone whose password was changed behind their back
    /// hears of it.
    static func changed(for user: User, at date: Date = .now) -> Email {
        Email(to: user.email, from: from, subject: "Your Vigie password changed", body: """
        The password of your Vigie account, \(user.email), changed at \(UTC.minute(date)) UTC. Every other session was logged out.

        If you didn't change it, reset it now and tell your organization's admin:
        \((try? Roost.url("/auth/reset")) ?? "/auth/reset")
        """)
    }
}
