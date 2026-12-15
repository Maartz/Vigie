import Roost

@ESWTemplate("account.esw")
struct AccountView {
    let user: User
    var pending: PhoneCode? = nil
    var nameForm: FormValues? = nil
    var passwordForm = FormValues([:])
    var phoneForm: FormValues? = nil
    var codeForm = FormValues([:])

    var nameValues: FormValues {
        nameForm ?? FormValues(["name": user.name ?? ""])
    }

    var phoneValues: FormValues {
        phoneForm ?? FormValues(["phone": pending?.phone ?? ""])
    }

    var phoneLabel: String {
        user.phone == nil ? "Phone number" : "New number"
    }

    var sendLabel: String {
        pending == nil ? "Text me a code" : "Text a new code"
    }
}
