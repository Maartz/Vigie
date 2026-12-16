import Roost

/// What the organization page opens over itself, from its URL.
enum OrganizationModal: Sendable {
    case rename(FormValues)
    case newOrganization
    case role(Member, FormValues)
    case deactivate(Member, FormValues)
    case reactivate(Member, FormValues)
    case invite(FormValues)
    case revoke(Invitation)
    case escalation(FormValues)
    case rotation(FormValues)
    case removeRotation
    case cover(FormValues)
    case channel(FormValues)
    /// The Twilio account texts go out from. Its form never holds the token.
    case texts(FormValues)
    case newToken(FormValues)
    /// The token just created, whose secret shows this once.
    case tokenCreated(name: String, secret: String)
    case revokeToken(ApiToken)

    /// The modal of `location`, or nil when it opens none for this reader.
    init?(_ location: LiveLocation, page: OrganizationView) {
        func member(_ key: String) -> Member? {
            location.value(key, as: UUID.self).flatMap { id in
                page.members.first { $0.membership.id == id }
            }
        }
        if location.query["new"] != nil {
            self = .newOrganization
        } else if location.query["cover"] != nil, page.canCover {
            self = .cover(page.coverForm)
        } else if !page.canManage {
            return nil
        } else if location.query["invite"] != nil {
            self = .invite(FormValues(["role": Membership.Role.responder.rawValue]))
        } else if let invitation = location.value("revoke", as: UUID.self).flatMap({ id in
            page.invitations.first { $0.id == id }
        }) {
            self = .revoke(invitation)
        } else if location.query["rename"] != nil {
            self = .rename(FormValues(["name": page.organization.name]))
        } else if location.query["escalation"] != nil {
            self = .escalation(FormValues(["minutes": page.organization.escalationMinutes.map(String.init) ?? "off"]))
        } else if location.query["channel"] != nil {
            // Never the saved URL: its path is the webhook's secret.
            self = .channel(FormValues(["url": ""]))
        } else if location.query["texts"] != nil {
            self = .texts(FormValues(["sid": page.organization.twilioAccountSid ?? "", "from": page.organization.twilioFrom ?? ""]))
        } else if location.query["rotation"] != nil {
            self = .rotation(page.rotationForm)
        } else if location.query["remove-rotation"] != nil, page.schedule != nil {
            self = .removeRotation
        } else if location.query["token"] != nil {
            self = .newToken(FormValues(["access": ApiToken.Access.read.rawValue]))
        } else if let row = location.value("revoke-token", as: UUID.self).flatMap({ id in
            page.tokens.first { $0.token.id == id }
        }) {
            self = .revokeToken(row.token)
        } else if let target = member("role"), target.membership.isActive {
            self = .role(target, FormValues(["role": target.role.rawValue, "external": target.membership.external ? "true" : ""]))
        } else if let target = member("deactivate"), target.membership.isActive {
            self = .deactivate(target, FormValues([:]))
        } else if let target = member("reactivate"), !target.membership.isActive {
            self = .reactivate(target, FormValues(["role": target.role.rawValue]))
        } else {
            return nil
        }
    }

    /// The member the modal is about.
    var target: Member? {
        switch self {
        case let .role(member, _), let .deactivate(member, _), let .reactivate(member, _): member
        case .rename, .newOrganization, .invite, .revoke, .escalation, .newToken, .tokenCreated, .revokeToken, .rotation, .removeRotation, .cover, .channel, .texts: nil
        }
    }

    var form: FormValues {
        switch self {
        case let .rename(form), let .role(_, form), let .deactivate(_, form), let .reactivate(_, form), let .invite(form),
             let .escalation(form), let .newToken(form), let .rotation(form), let .cover(form), let .channel(form), let .texts(form): form
             case .newOrganization, .revoke, .tokenCreated, .revokeToken, .removeRotation: FormValues([:])
        }
    }

    /// The same modal, with its form as the reader filled it in.
    func with(_ form: FormValues) -> OrganizationModal {
        switch self {
        case .rename: .rename(form)
        case .newOrganization, .revoke, .tokenCreated, .revokeToken, .removeRotation: self
        case .newToken: .newToken(form)
        case .invite: .invite(form)
        case .rotation: .rotation(form)
        case .cover: .cover(form)
        case .channel: .channel(form)
        // The token typed never comes back into the page.
        case .texts: .texts(FormValues(form.values.filter { $0.key != "token" }, errors: form.errors))
        case .escalation: .escalation(form)
        case let .role(member, _): .role(member, form)
        case let .deactivate(member, _): .deactivate(member, form)
        case let .reactivate(member, _): .reactivate(member, form)
        }
    }

    /// The same modal on fresh data, or nil if the reader can't use it anymore or its
    /// member changed in a way that ends it.
    func refreshed(in page: OrganizationView) -> OrganizationModal? {
        if case .newOrganization = self {
            return self
        }
        if case .cover = self {
            return page.canCover ? self : nil
        }
        guard page.canManage else { return nil }
        if case let .revoke(invitation) = self {
            return page.invitations.first { $0.id == invitation.id }.map(OrganizationModal.revoke)
        }
        if case .removeRotation = self {
            return page.schedule == nil ? nil : self
        }
        if case let .revokeToken(token) = self {
            return page.tokens.first { $0.token.id == token.id }.map { .revokeToken($0.token) }
        }
        guard let target else { return self }
        guard let fresh = page.members.first(where: { $0.membership.id == target.membership.id }) else { return nil }
        switch self {
        case .role where fresh.membership.isActive: return .role(fresh, form)
        case .deactivate where fresh.membership.isActive: return .deactivate(fresh, form)
        case .reactivate where !fresh.membership.isActive: return .reactivate(fresh, form)
        default: return nil
        }
    }
}

@ESWTemplate("organization.live.hesw")
struct OrganizationView {
    static let roles = [(value: "admin", label: "Admin"), (value: "responder", label: "Responder"), (value: "observer", label: "Observer")]

    let organization: Organization
    /// Everyone who has been a member, the active ones first.
    let members: [Member]
    /// The reader.
    let me: Member
    /// The open invitations, which only admins see.
    var invitations: [Invitation] = []
    /// Nobody receives the organization's alerts.
    var noResponder = false
    /// The live API tokens, which only admins see.
    var tokens: [TokenRow] = []
    /// The on-call rotation, or nil when there is none.
    var schedule: OnCallSchedule? = nil
    /// Who can be on call, which only admins see: they place them in the rotation.
    var eligible: [Teammate] = []
    /// When the page was read, for who is on call.
    var now = Date.now
    /// Who is on call now, covers applied.
    var onCall: OnCallSchedule.Now? = nil
    /// The covers that haven't ended, the soonest first.
    var covers: [OnCallCover] = []
    var modal: OrganizationModal? = nil
    /// The tab open: members, escalation or API tokens.
    var tab = OrganizationTab.members
    /// What the last action did, such as sending an invitation.
    var notice: String? = nil
    /// Why the last action failed, outside a modal.
    var problem: String? = nil

    var canManage: Bool {
        me.can(.manageMembers)
    }

    var canViewAudit: Bool {
        me.can(.viewAudit)
    }

    /// Where closing a modal goes: the tab it opened over.
    var tabPath: String {
        tab.path
    }

    var onMembers: Bool {
        tab == .members
    }

    var onOnCall: Bool {
        tab == .onCall
    }

    var canManageOnCall: Bool {
        me.can(.manageOnCall)
    }

    var onTokens: Bool {
        tab == .tokens && canManage
    }

    /// The active responders: they get every incident and certificate alert.
    var responders: [Member] {
        active.filter { $0.role == .responder }
    }

    var admins: [Member] {
        active.filter { $0.role == .admin }
    }

    /// "Ada, Bob and Cy", in English whatever the server's locale.
    func names(_ members: [Member]) -> String {
        let names = members.map(\.user.displayName)
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    var active: [Member] {
        members.filter(\.membership.isActive)
    }

    var deactivated: [Member] {
        members.filter { !$0.membership.isActive }
    }

    var headcount: String {
        active.count == 1 ? "1 active member" : "\(active.count) active members"
    }

    var modalTitle: String {
        switch modal {
        case .rename?: "Rename the organization"
        case .newOrganization?: "New organization"
        case let .role(member, _)?: "Change the role of \(member.user.displayName)"
        case let .deactivate(member, _)?: "Deactivate \(member.user.displayName)?"
        case let .reactivate(member, _)?: "Reactivate \(member.user.displayName)"
        case .invite?: "Invite a member"
        case let .revoke(invitation)?: "Revoke the invitation to \(invitation.email)?"
        case .escalation?: "Escalation"
        case .newToken?: "New API token"
        case let .tokenCreated(name, _)?: "Token “\(name)” created"
        case let .revokeToken(token)?: "Revoke the token “\(token.name)”?"
        case .rotation?: schedule == nil ? "Set up the rotation" : "Edit the rotation"
        case .removeRotation?: "Remove the rotation?"
        case .cover?: "Cover a shift"
        case .channel?: "On-call channel"
        case .texts?: "Texts"
        case nil: ""
        }
    }

    var isRenaming: Bool {
        if case .rename? = modal {
            true
        } else {
            false
        }
    }

    var isStarting: Bool {
        if case .newOrganization? = modal {
            true
        } else {
            false
        }
    }

    var changingRole: Bool {
        if case .role? = modal {
            true
        } else {
            false
        }
    }

    var deactivating: Bool {
        if case .deactivate? = modal {
            true
        } else {
            false
        }
    }

    var reactivating: Bool {
        if case .reactivate? = modal {
            true
        } else {
            false
        }
    }

    var inviting: Bool {
        if case .invite? = modal {
            true
        } else {
            false
        }
    }

    var revoking: Bool {
        if case .revoke? = modal {
            true
        } else {
            false
        }
    }

    var settingEscalation: Bool {
        if case .escalation? = modal {
            true
        } else {
            false
        }
    }

    var editingRotation: Bool {
        if case .rotation? = modal {
            true
        } else {
            false
        }
    }

    var removingRotation: Bool {
        if case .removeRotation? = modal {
            true
        } else {
            false
        }
    }

    var coveringShift: Bool {
        if case .cover? = modal {
            true
        } else {
            false
        }
    }

    var settingTexts: Bool {
        if case .texts? = modal {
            true
        } else {
            false
        }
    }

    var settingChannel: Bool {
        if case .channel? = modal {
            true
        } else {
            false
        }
    }

    var creatingToken: Bool {
        if case .newToken? = modal {
            true
        } else {
            false
        }
    }

    var revokingToken: Bool {
        if case .revokeToken? = modal {
            true
        } else {
            false
        }
    }

    /// The secret of the token just created, shown once.
    var createdSecret: String? {
        if case let .tokenCreated(_, secret)? = modal {
            secret
        } else {
            nil
        }
    }

    static let accessOptions = ApiToken.Access.allCases.map { (value: $0.rawValue, label: $0.name) }

    /// The origin the API answers on, for the examples.
    var apiBase: String {
        (try? Roost.url("/api/v1")) ?? "/api/v1"
    }

    var curlExample: String {
        "curl -H \"Authorization: Bearer vig_…\" \(apiBase)/monitors"
    }

    let maintenanceExample = #"{"minutes": 30, "reason": "Deploy"}"#

    static let escalationOptions = Organization.escalationChoices.map { (value: String($0), label: "\($0) minutes") }
        + [(value: "off", label: "Never")]

    /// What happens to an incident nobody takes.
    var escalationText: String {
        guard let minutes = organization.escalationMinutes else {
            return "Off: Vigie never escalates an incident nobody takes."
        }
        let whom = schedule == nil ? "the admins by mail" : "every responder and admin by mail, and texts whoever confirmed a phone"
        return "When nobody takes an incident within \(minutes) minutes of its opening and its monitor is still down, Vigie alerts \(whom), once."
    }

    // MARK: - On call

    /// The shift under way, or nil without a rotation.
    var shift: OnCallSchedule.Shift? {
        schedule?.shift(at: now)
    }

    func name(of userId: UUID) -> String {
        members.first { $0.user.id == userId }?.user.displayName ?? "A former member"
    }

    var onCallName: String {
        onCall.map { name(of: $0.user) } ?? ""
    }

    /// "Mon 22 Dec, 09:00 CET": when the person on call now hands over.
    var shiftEnd: String {
        onCall.map { when($0.until, zone: true) } ?? ""
    }

    /// "Rex Alvarez", whom the person on call now covers; empty without a cover.
    var coveredName: String {
        guard onCall?.cover != nil, let shift else { return "" }
        return name(of: shift.member)
    }

    /// "Wed 17 Dec, 18:00", with " CET" if `zone`, in the rotation's time zone.
    func when(_ date: Date, zone: Bool = false) -> String {
        OnCallContext.spoken(date, in: schedule?.timeZone ?? TimeZone(identifier: OnCallContext.defaultTimeZone)!, zone: zone)
    }

    /// The next 14 days, from today's midnight in the rotation's zone; nil without a rotation.
    var timeline: OnCallTimeline? {
        schedule.map { OnCallTimeline(schedule: $0, covers: covers, now: now) { name(of: $0) } }
    }

    var timelineDays: [OnCallTimeline.Day] {
        timeline?.days ?? []
    }

    var timelineRows: [OnCallTimeline.Row] {
        timeline?.rows ?? []
    }

    /// Where the line that marks now stands.
    var timelineNowStyle: String {
        String(format: "--at: %.3f", timeline?.now ?? 0)
    }

    func dayClass(_ day: OnCallTimeline.Day) -> String {
        ["tl-day", day.weekend ? "weekend" : "", day.today ? "today" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// What the organization set up to send texts.
    var textsSetup: TwilioAccount.Setup {
        TwilioAccount.setup(of: organization)
    }

    var textsReady: Bool {
        if case .ready = textsSetup { true } else { false }
    }

    var textsConnected: Bool {
        textsSetup != .none
    }

    /// The Texts line of the On-call tab: the account, or what's missing.
    var textsLine: String {
        switch textsSetup {
        case let .ready(account):
            "Twilio, from \(account.from) (account \(OnCallContext.accountHint(account.sid)))."
        case .unreadable:
            "Re-enter the Twilio token: Vigie can't read it any more. Pages go by mail meanwhile."
        case .none:
            "Not set up. On-call needs texts: connect a Twilio account."
                + (Texts.outboxFallback ? " Until then, texts go to /dev/texts." : " Until then, pages go by mail only.")
        }
    }

    /// The URL to paste in Twilio, under the number's "A message comes in".
    var textsWebhook: String {
        (try? TwilioController.url(of: organization.id)) ?? ""
    }

    /// Where the channel posts: only its host, since a webhook's path holds its secret.
    var channelHost: String? {
        organization.onCallWebhookUrl.flatMap { URL(string: $0)?.host }
    }

    /// Responders and admins cover a shift once there is a rotation.
    var canCover: Bool {
        schedule != nil && me.can(.actOnIncident)
    }

    /// The covers, as the On-call tab lists them.
    var coverRows: [CoverRow] {
        covers.filter { $0.endsAt > now }.map { cover in
            let planned = schedule?.shift(at: cover.startsAt)?.member
            return CoverRow(
                id: cover.id,
                who: planned.map { "\(name(of: cover.userId)) for \(name(of: $0))" } ?? name(of: cover.userId),
                period: "\(when(cover.startsAt)) to \(when(cover.endsAt, zone: true))",
                removable: OnCallContext.canRemove(cover, as: me)
            )
        }
    }

    /// The cover modal's fields: the reader, from the next hour for 12 hours.
    var coverForm: FormValues {
        let zone = schedule?.timeZone ?? TimeZone(identifier: OnCallContext.defaultTimeZone)!
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.up) * 3600)
        return FormValues([
            "user_id": me.user.id.uuidString,
            "starts_at": OnCallContext.field(start, in: zone),
            "ends_at": OnCallContext.field(start.addingTimeInterval(12 * 3600), in: zone),
        ])
    }

    /// Whom an admin can put on call; others cover a shift themselves.
    var coverOptions: [(value: String, label: String)] {
        eligible.map { (value: $0.id.uuidString, label: $0.name) }
    }

    /// "Times in Europe/Paris, the rotation's time zone."
    var coverZoneHint: String {
        "Times in \(schedule?.timeZone.identifier ?? OnCallContext.defaultTimeZone), the rotation's time zone."
    }

    /// "Mondays at 09:00, Europe/Paris".
    var rotationText: String {
        schedule.map(OnCallContext.handoff(of:)) ?? ""
    }

    /// The rotation's members, in their turn.
    var rotationOrder: [(id: UUID, name: String)] {
        (schedule?.members ?? []).map { (id: $0, name: name(of: $0)) }
    }

    /// Responders and admins who can't be on call yet, for want of a confirmed number.
    var missingPhones: [Member] {
        active.filter { $0.role.can(.actOnIncident) && $0.user.phoneConfirmedAt == nil }
    }

    /// The rotation modal's fields: the rotation as it stands, or, for a new one, Mondays at
    /// 09:00 in Paris with everyone eligible in turn, by name.
    var rotationForm: FormValues {
        var values = ["cadence": "weekly", "weekday": "2", "minute": "09:00", "time_zone": OnCallContext.defaultTimeZone]
        guard let schedule else {
            for (index, teammate) in eligible.enumerated() {
                values["place-\(teammate.id)"] = String(index + 1)
            }
            return FormValues(values)
        }
        values["cadence"] = schedule.cadence.rawValue
        values["weekday"] = schedule.weekday.map(String.init) ?? "2"
        values["minute"] = String(format: "%02d:%02d", schedule.minute / 60, schedule.minute % 60)
        values["time_zone"] = schedule.timeZone.identifier
        for (index, userId) in schedule.members.enumerated() {
            values["place-\(userId)"] = String(index + 1)
        }
        return FormValues(values)
    }

    static let cadenceOptions = [(value: "weekly", label: "Every week"), (value: "daily", label: "Every day")]

    /// Monday first; the values are `Calendar`'s, where Sunday is 1.
    static let weekdayOptions = [2, 3, 4, 5, 6, 7, 1].map { (value: String($0), label: OnCallContext.weekdays[$0 - 1]) }

    static let timeZoneOptions = TimeZone.knownTimeZoneIdentifiers.map { (value: $0, label: $0.replacingOccurrences(of: "_", with: " ")) }

    /// "Not on call", then a place for each eligible person.
    var placeOptions: [(value: String, label: String)] {
        [(value: "", label: "Not on call")] + eligible.indices.map { (value: String($0 + 1), label: String($0 + 1)) }
    }

    /// "Invited by ada@acme.test · expires Dec 20, 2026", or "Expired".
    func status(_ invitation: Invitation) -> String {
        let inviter = members.first { $0.user.id == invitation.invitedBy }?.user.email ?? "an admin"
        guard invitation.isPending() else { return "Invited by \(inviter) · expired" }
        return "Invited by \(inviter) · expires \(invitation.expiresAt.formatted(date: .abbreviated, time: .omitted))"
    }

    var form: FormValues {
        modal?.form ?? FormValues([:])
    }

    /// The rules that refused the change, such as the last admin's.
    var refusals: [String] {
        form.errors.modelErrors
    }

    func roleName(_ role: Membership.Role) -> String {
        role.rawValue.capitalized
    }

    func since(_ member: Member) -> String {
        (member.membership.deactivatedAt ?? member.membership.createdAt).formatted(date: .abbreviated, time: .omitted)
    }

    func isMe(_ member: Member) -> Bool {
        member.user.id == me.user.id
    }
}

/// A live API token on the organization page.
struct TokenRow: Sendable {
    let token: ApiToken
    let creator: String

    var access: String {
        token.access.name
    }

    /// "Used 3 min ago", or "Never used".
    var usage: String {
        token.lastUsedAt.map { "Used \($0.elapsed) ago" } ?? "Never used"
    }

    var created: String {
        "By \(creator), \(token.createdAt.formatted(date: .abbreviated, time: .omitted))"
    }
}

/// A cover on the On-call tab.
struct CoverRow: Sendable {
    let id: UUID
    /// "Sam Okafor for Rex Alvarez".
    let who: String
    /// "Wed 17 Dec, 18:00 to Thu 18 Dec, 08:00 CET".
    let period: String
    /// The reader can remove it: they made it, they cover, or they're admin.
    let removable: Bool
}
