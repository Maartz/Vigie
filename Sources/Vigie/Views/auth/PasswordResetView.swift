import Roost

/// Asking for a reset link, then the answer, which never says whether an account uses the
/// email.
@ESWTemplate("password_reset.esw")
struct PasswordResetView {
    var email: String = ""
    var sent = false
}

/// The new password's form, from a reset link; or why the link no longer works.
@ESWTemplate("new_password.esw")
struct NewPasswordView {
    let token: String
    let works: Bool
    var form = FormValues([:])
}
