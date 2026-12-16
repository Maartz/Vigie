
import Roost

/// Who is on call in an organization: its rotation, its covers, its pages, the replies to
/// them, and the channel that hears of handoffs. Pages, jobs and the escalation go through
/// it, and nothing else of the domain. Everyone reads it; admins change the rotation. A job
/// builds it without a member.
struct OnCallContext: Sendable {
    static let defaultTimeZone = "Europe/Paris"

    let organizationId: UUID
    let member: Member?
    let repo: any Repo
    /// Posts to the channel; without one, the channel hears nothing.
    let jobs: (any RoostJobQueue)?

    init(organizationId: UUID, member: Member? = nil, repo: any Repo, jobs: (any RoostJobQueue)? = nil) {
        self.organizationId = organizationId
        self.member = member
        self.repo = repo
        self.jobs = jobs
    }

    init(member: Member, repo: any Repo, jobs: (any RoostJobQueue)? = nil) {
        self.init(organizationId: member.organizationId, member: member, repo: repo, jobs: jobs)
    }

    /// The organization's rotation, or nil when it has none.
    func schedule() async throws -> OnCallSchedule? {
        try await Self.schedule(of: organizationId, in: repo)
    }

    /// Saves the rotation's rule and members, in their turn. Whoever is on call now stays on
    /// call while still a member: the turns go on from them.
    func save(
        cadence: OnCallSchedule.Cadence, weekday: Int?, minute: Int, timeZone: String, members: [UUID], now: Date = .now
    ) async throws {
        let admin = try admin()
        let organizationId = organizationId
        var errors = ValidationErrors()
        if cadence == .weekly, !(1 ... 7).contains(weekday ?? 0) {
            errors.add(field: "weekday", "Pick a day")
        }
        if !(0 ..< 24 * 60).contains(minute) {
            errors.add(field: "minute", "Pick a time")
        }
        if TimeZone(identifier: timeZone) == nil {
            errors.add(field: "time_zone", "Pick a time zone")
        }
        if members.isEmpty {
            errors.add(field: "members", "Put someone on call, or remove the rotation")
        } else if Set(members).count != members.count {
            errors.add(field: "members", "Give each person a different place")
        }
        if !errors.isValid {
            throw errors
        }
        try await checkEligible(members)

        try await repo.atomically { tx in
            // One save at a time: two admins saving at once would each insert a rotation.
            _ = try await tx.query(Organization.self).where { $0.id == organizationId }.lock().first()
            let current = try await Self.schedule(of: organizationId, in: tx)?.shift(at: now)?.member
            let schedule = OnCallSchedule.anchored(
                cadence: cadence, weekday: cadence == .weekly ? weekday : nil, minute: minute,
                timeZone: TimeZone(identifier: timeZone)!, members: members, keeping: current, now: now
            )
            let saved: Rotation
            if let existing = try await tx.query(Rotation.self).where({ $0.organizationId == organizationId }).first() {
                saved = try await tx.update(
                    Rotation.self, id: existing.id,
                    Changes<Rotation>().setting(\.cadence, to: schedule.cadence).setting(\.weekday, to: schedule.weekday)
                        .setting(\.minute, to: minute).setting(\.timeZone, to: timeZone)
                        .setting(\.startsAt, to: schedule.startsAt).setting(\.updatedAt, to: now)
                )
            } else {
                var rotation = Rotation()
                rotation.organizationId = organizationId
                rotation.cadence = schedule.cadence
                rotation.weekday = schedule.weekday
                rotation.minute = minute
                rotation.timeZone = timeZone
                rotation.startsAt = schedule.startsAt
                saved = try await tx.insert(rotation)
            }
            // Spectro deletes by id only (FRICTIONS #17).
            for old in try await tx.query(RotationMember.self).where({ $0.rotationId == saved.id }).all() {
                try await tx.delete(RotationMember.self, id: old.id)
            }
            for (position, userId) in members.enumerated() {
                var place = RotationMember()
                place.rotationId = saved.id
                place.userId = userId
                place.position = position
                _ = try await tx.insert(place)
            }
            let emails = try await tx.query(User.self).where { $0.id.in(members) }.all()
                .sorted { members.firstIndex(of: $0.id)! < members.firstIndex(of: $1.id)! }.map(\.email)
            try await AuditLog.record(
                "on_call.rotation_saved", by: admin.user, organization: organizationId,
                subject: ("rotation", saved.id.uuidString),
                details: ["handoff": Self.handoff(of: schedule), "members": emails.joined(separator: ", ")], in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    /// Removes the rotation: nobody is on call, and alerts go out as they did before.
    func removeRotation() async throws {
        let admin = try admin()
        let organizationId = organizationId
        try await repo.atomically { tx in
            guard let rotation = try await tx.query(Rotation.self).where({ $0.organizationId == organizationId }).lock(.update).first() else {
                throw NexusHTTPError(.notFound, message: "There's no rotation")
            }
            try await tx.delete(Rotation.self, id: rotation.id)
            // A rotation set up again announces whoever is on call, even the same person.
            _ = try await tx.update(Organization.self, id: organizationId, Changes<Organization>().setting(\.onCallAnnouncedUserId, to: nil))
            try await AuditLog.record(
                "on_call.rotation_removed", by: admin.user, organization: organizationId,
                subject: ("rotation", rotation.id.uuidString), in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    /// Who can be on call: active responders and admins with a confirmed number, by name.
    func eligible() async throws -> [Teammate] {
        try await candidates().filter { $0.user.phoneConfirmedAt != nil }
            .map { Teammate(id: $0.user.id, name: $0.user.displayName, role: $0.membership.role) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Covers

    /// Who is on call at `date`, covers applied; nil without a rotation.
    func now(at date: Date = .now) async throws -> OnCallSchedule.Now? {
        guard let schedule = try await schedule() else { return nil }
        return try await schedule.resolve(covers: covers(from: date), at: date)
    }

    /// Who is on call at `date` and until when, in words, for the monitors page; nil without
    /// a rotation.
    func headline(at date: Date = .now) async throws -> OnCallHeadline? {
        guard let schedule = try await schedule(), let now = try await schedule.resolve(covers: covers(from: date), at: date),
              let user = try await repo.get(User.self, id: now.user)
        else { return nil }
        return OnCallHeadline(name: user.displayName, until: Self.spoken(now.until, in: schedule.timeZone, zone: true))
    }

    /// The covers that haven't ended at `date`, the soonest first.
    func covers(from date: Date) async throws -> [OnCallCover] {
        let organizationId = organizationId
        return try await repo.query(OnCallCover.self)
            .where { $0.organizationId == organizationId && $0.endsAt > date }
            .orderBy(\.startsAt, .asc)
            .all()
    }

    /// Puts `user` on call from `start` to `end`, whoever the rotation has then. Responders and
    /// admins cover a shift themselves; admins also put any eligible member on call.
    func cover(by user: UUID, from start: Date?, to end: Date?, now: Date = .now) async throws {
        guard let member, member.can(.actOnIncident) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        guard user == member.user.id || member.can(.manageOnCall) else {
            throw NexusHTTPError(.forbidden, message: "Only admins put someone else on call")
        }
        guard let schedule = try await schedule() else {
            throw NexusHTTPError(.notFound, message: "There's no rotation")
        }
        var errors = ValidationErrors()
        if start == nil {
            errors.add(field: "starts_at", "Pick when it starts")
        }
        if let end {
            if let start, end <= start {
                errors.add(field: "ends_at", "End after the start")
            } else if end <= now {
                errors.add(field: "ends_at", "End it later than now")
            }
        } else {
            errors.add(field: "ends_at", "Pick when it ends")
        }
        if !errors.isValid {
            throw errors
        }
        try await checkEligible([user], field: "user_id")
        guard let start, let end else { return }

        let organizationId = organizationId
        let message = try await repo.atomically { tx in
            var cover = OnCallCover()
            cover.organizationId = organizationId
            cover.userId = user
            cover.startsAt = start
            cover.endsAt = end
            cover.createdBy = member.user.id
            let saved = try await tx.insert(cover)
            try await AuditLog.record(
                "on_call.cover_added", by: member.user, organization: organizationId,
                subject: ("cover", saved.id.uuidString), details: Self.coverDetails(saved, schedule, in: tx), in: tx
            )
            return try await Self.coverMessage(saved, schedule, "covers", in: tx)
        }
        await OrganizationEvent.broadcast(organizationId)
        try await post("\(message). Added by \(member.user.displayName).")
    }

    /// Removes a cover: its author, the person covering or an admin can.
    func removeCover(_ id: UUID) async throws {
        guard let member else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        let organizationId = organizationId
        guard let cover = try await repo.get(OnCallCover.self, id: id), cover.organizationId == organizationId else {
            throw NexusHTTPError(.notFound, message: "There's no such cover")
        }
        guard Self.canRemove(cover, as: member) else {
            throw NexusHTTPError(.forbidden, message: "Only its author, the person covering or an admin removes a cover")
        }
        let schedule = try await schedule()
        let message = try await repo.atomically { tx in
            // Locked: of two removals at once, the second finds nothing to remove.
            guard try await tx.query(OnCallCover.self).where({ $0.id == id }).lock(.update).first() != nil else {
                throw NexusHTTPError(.notFound, message: "There's no such cover")
            }
            try await tx.delete(OnCallCover.self, id: cover.id)
            try await AuditLog.record(
                "on_call.cover_removed", by: member.user, organization: organizationId,
                subject: ("cover", cover.id.uuidString), details: Self.coverDetails(cover, schedule, in: tx), in: tx
            )
            return try await Self.coverMessage(cover, schedule, "no longer covers", in: tx)
        }
        await OrganizationEvent.broadcast(organizationId)
        try await post("\(message). Removed by \(member.user.displayName).")
    }

    static func canRemove(_ cover: OnCallCover, as member: Member) -> Bool {
        member.can(.manageOnCall) || cover.createdBy == member.user.id || cover.userId == member.user.id
    }

    /// A `datetime-local` field's "2026-12-17T18:00", read in the rotation's time zone.
    static func parseField(_ value: String, in timeZone: TimeZone) -> Date? {
        guard let match = value.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
              let hour = Int(match.4), let minute = Int(match.5)
        else { return nil }
        guard (1...12).contains(month), (1...31).contains(day), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // A time the clocks skip, 02:30 the night they go forward, moves on by the gap.
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)),
              calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month
        else { return nil }
        return date
    }

    /// `date` as a `datetime-local` field shows it, in the rotation's time zone.
    static func field(_ date: Date, in timeZone: TimeZone) -> String {
        fieldFormat(timeZone).string(from: date)
    }

    private static func fieldFormat(_ timeZone: TimeZone) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return format
    }

    /// For the audit log: who covers whom, and when, in the rotation's time zone.
    private static func coverDetails(
        _ cover: OnCallCover, _ schedule: OnCallSchedule?, in repo: any Repo
    ) async throws -> [String: String] {
        let zone = schedule?.timeZone ?? TimeZone(identifier: defaultTimeZone)!
        let planned = schedule?.shift(at: cover.startsAt)?.member
        let ids = [cover.userId] + (planned.map { [$0] } ?? [])
        let users = try await repo.query(User.self).where { $0.id.in(ids) }.all()
        func email(_ id: UUID?) -> String? {
            users.first { $0.id == id }?.email
        }
        func time(_ date: Date) -> String {
            field(date, in: zone).replacingOccurrences(of: "T", with: " ")
        }
        var details = ["covers": email(cover.userId) ?? "", "from": time(cover.startsAt), "to": "\(time(cover.endsAt)), \(zone.identifier)"]
        details["for"] = email(planned)
        return details
    }

    // MARK: - Replies

    /// How long a page can be answered.
    static let replyWindow: TimeInterval = 24 * 3600

    /// A text someone sent Vigie. "1", spaces aside, takes the incident of the last page this
    /// number got in the last 24 hours, for the person paged, if they can still act on it and
    /// nobody has it; Vigie answers what happened. Static: a text doesn't say its organization,
    /// the page does. A number without a recent page gets no answer. A provider's webhook
    /// will call it, as the dev page does.
    /// With an `organization`, as from its Twilio webhook, only that organization's pages count.
    static func reply(from phone: String, body: String, organization: UUID? = nil, now: Date = .now, repo: any Repo) async throws {
        try await Texts.keep(.incoming, phone: phone, body: body, in: repo)
        let since = now.addingTimeInterval(-replyWindow)
        // The newest page to this number, among the organization's when one is given.
        var found: (Page, Incident, Monitor)?
        for page in try await repo.query(Page.self).where({ $0.phone == phone && $0.createdAt >= since }).orderBy(\.createdAt, .desc).all() {
            guard let incident = try await repo.get(Incident.self, id: page.incidentId),
                  let monitor = try await repo.get(Monitor.self, id: incident.monitorId) else { continue }
            if organization == nil || monitor.organizationId == organization {
                found = (page, incident, monitor)
                break
            }
        }
        guard let (page, incident, monitor) = found,
            let user = try await repo.get(User.self, id: page.userId),
            // The number may have changed hands since the page.
            user.phone == phone, user.phoneConfirmedAt != nil,
            let member = try await Member.of(user, in: monitor.organizationId, repo: repo), member.can(.actOnIncident)
        else { return }

        let answer: String
        if body.filter({ !$0.isWhitespace }) != "1" {
            answer = "Vigie: reply 1 to take the incident."
        } else {
            if !incident.isClosed, !incident.isRecovered, incident.assigneeId == nil {
                // Someone may take it in between: the answer reads it again. Any other failure
                // goes up, so that nobody is told it's theirs when it isn't.
                do {
                    try await IncidentsContext(member: member, repo: repo).take(incident.id, onlyIfNobodyHasIt: true, byText: true)
                } catch is ValidationErrors {}
            }
            answer = try await taken(incident.id, by: user, monitor: monitor, in: repo)
        }
        try await Texts.sender(for: monitor.organizationId, repo: repo)?.send(to: phone, body: Texts.ascii(answer))
    }

    /// What a reply "1" got: the incident, someone else had it, or it's over.
    private static func taken(_ id: UUID, by user: User, monitor: Monitor, in repo: any Repo) async throws -> String {
        guard let incident = try await repo.get(Incident.self, id: id), !incident.isClosed, !incident.isRecovered else {
            return "Vigie: that incident is over."
        }
        guard let assignee = incident.assigneeId else { return "Vigie: that didn't work. Reply 1 again." }
        if assignee != user.id {
            let name = try await repo.get(User.self, id: assignee)?.displayName ?? "Someone"
            return "Vigie: \(name) has it already."
        }
        let name = Texts.fit(name: monitor.name, detail: nil) { name, _ in "Vigie: you have the \(name) incident." }
        return "\(name) \(try Roost.url("/incidents/\(id)"))"
    }

    // MARK: - The channel

    /// Sets the Slack or Discord webhook that hears of handoffs and covers; an empty `url`
    /// removes it. The next handoff check posts who is on call now, which shows it works.
    func setChannel(_ url: String) async throws {
        let admin = try admin()
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            guard let parsed = URL(string: trimmed), parsed.scheme == "https", parsed.host?.isEmpty == false else {
                throw Self.problem("url", "Paste the webhook's https:// URL")
            }
        }
        let organizationId = organizationId
        try await repo.atomically { tx in
            _ = try await tx.update(
                Organization.self, id: organizationId,
                Changes<Organization>().setting(\.onCallWebhookUrl, to: trimmed.isEmpty ? nil : trimmed)
                    .setting(\.onCallAnnouncedUserId, to: nil)
            )
            // Only the host: a webhook's path holds its secret.
            try await AuditLog.record(
                "on_call.channel_changed", by: admin.user, organization: organizationId,
                subject: ("organization", organizationId.uuidString), details: ["channel": trimmed.isEmpty ? "none" : URL(string: trimmed)?.host ?? "?"], in: tx
            )
        }
        await OrganizationEvent.broadcast(organizationId)
    }

    /// Posts each handoff to its organization's channel: whenever whoever is on call isn't
    /// whom the channel heard last, covers included. Run each minute; an organization's row
    /// lock keeps two runs from posting the same handoff.
    static func announceHandoffs(at date: Date = .now, repo: any Repo, jobs: (any RoostJobQueue)?) async throws {
        guard let jobs else { return }
        let organizations = try await repo.query(Organization.self).where { $0.onCallWebhookUrl.isNotNull() }.select(\.id).all()
        // One organization's failure doesn't keep the others from hearing their handoffs.
        var failure: (any Error)?
        for organizationId in organizations {
            do {
                try await announceHandoff(of: organizationId, at: date, repo: repo, jobs: jobs)
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
    }

    private static func announceHandoff(of organizationId: UUID, at date: Date, repo: any Repo, jobs: any RoostJobQueue) async throws {
        let post: (url: String, text: String, previous: UUID?)? = try await repo.atomically { tx in
            guard let organization = try await tx.query(Organization.self).where({ $0.id == organizationId }).lock().first(),
                  let url = organization.onCallWebhookUrl,
                  let schedule = try await Self.schedule(of: organizationId, in: tx)
            else { return nil }
            let context = OnCallContext(organizationId: organizationId, repo: tx)
            guard let now = try await context.now(at: date), now.user != organization.onCallAnnouncedUserId else { return nil }
            _ = try await tx.update(
                Organization.self, id: organizationId, Changes<Organization>().setting(\.onCallAnnouncedUserId, to: now.user)
            )
            let ids = [now.user] + [organization.onCallAnnouncedUserId, schedule.shift(at: date)?.member].compactMap { $0 }
            let users = try await tx.query(User.self).where { $0.id.in(ids) }.all()
            func name(_ id: UUID?) -> String? {
                users.first { $0.id == id }?.displayName
            }
            var text = "\(name(now.user) ?? "Someone") is on call until \(spoken(now.until, in: schedule.timeZone, zone: true))"
            if now.cover != nil, let covered = name(schedule.shift(at: date)?.member) {
                text += ", covering for \(covered)"
            }
            if let previous = name(organization.onCallAnnouncedUserId) {
                text += ", after \(previous)"
            }
            return (url, text + ".", organization.onCallAnnouncedUserId)
        }
        guard let post else { return }
        do {
            try await jobs.push(SendWebhookJob.self, parameters: .init(url: post.url, text: post.text))
        } catch {
            // Not posted: the next run tries again.
            _ = try? await repo.update(
                Organization.self, id: organizationId, Changes<Organization>().setting(\.onCallAnnouncedUserId, to: post.previous)
            )
            throw error
        }
    }

    /// "Wed 17 Dec, 18:00", with " CET" if `zone`, in `timeZone`.
    static func spoken(_ date: Date, in timeZone: TimeZone, zone: Bool = false) -> String {
        let formatter = DateFormatter()
        // en_GB names European zones (CET); en_US writes GMT+1.
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = zone ? "EEE d MMM, HH:mm zzz" : "EEE d MMM, HH:mm"
        return formatter.string(from: date)
    }

    /// Posts `text` to the channel, if there is one and a queue to send it.
    private func post(_ text: String) async throws {
        guard let jobs, let url = try await repo.get(Organization.self, id: organizationId)?.onCallWebhookUrl else { return }
        try await jobs.push(SendWebhookJob.self, parameters: .init(url: url, text: text))
    }

    /// "Sam Okafor covers Rex Alvarez on call from Thu 17 Dec, 18:00 to Fri 18 Dec, 08:00 CET."
    private static func coverMessage(
        _ cover: OnCallCover, _ schedule: OnCallSchedule?, _ verb: String, in repo: any Repo
    ) async throws -> String {
        let zone = schedule?.timeZone ?? TimeZone(identifier: defaultTimeZone)!
        let planned = schedule?.shift(at: cover.startsAt)?.member
        let users = try await repo.query(User.self).where { $0.id.in([cover.userId] + [planned].compactMap { $0 }) }.all()
        let who = users.first { $0.id == cover.userId }?.displayName ?? "Someone"
        let whom = users.first { $0.id == planned }.map { " \($0.displayName)" } ?? ""
        return "\(who) \(verb)\(whom) on call from \(spoken(cover.startsAt, in: zone)) to \(spoken(cover.endsAt, in: zone, zone: true))"
    }

    // MARK: - Paging

    /// Whom an alert goes to at an instant.
    enum Paging: Sendable {
        /// The person on call, who has a confirmed number and still acts on incidents.
        case onCall(User)
        /// Every responder, as without a rotation; `unreachable` is the person on call who
        /// can't be paged: deactivated, an observer now, or without a confirmed number.
        case everyone(unreachable: User?)
    }

    /// Whom an alert pages at `date`. `UptimeContext` and `Escalation` build the context
    /// without a member, on their transaction.
    func paging(at date: Date = .now) async throws -> Paging {
        guard let now = try await now(at: date), let user = try await repo.get(User.self, id: now.user) else {
            return .everyone(unreachable: nil)
        }
        let organizationId = organizationId
        let membership = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.userId == now.user }
            .first()
        guard let membership, membership.isActive, membership.role.can(.actOnIncident), user.phoneConfirmedAt != nil, user.phone != nil
        else { return .everyone(unreachable: user) }
        return .onCall(user)
    }

    /// The numbers an escalation texts: active responders and admins with a confirmed one.
    func reachable() async throws -> [(user: UUID, phone: String)] {
        try await candidates().compactMap { candidate in
            guard candidate.user.phoneConfirmedAt != nil, let phone = candidate.user.phone else { return nil }
            return (user: candidate.user.id, phone: phone)
        }
    }

    /// Whom Vigie paged first about each of `incidents`, by name: the person on call, before
    /// an escalation texts everyone.
    static func paged(_ incidents: [UUID], in repo: any Repo) async throws -> [UUID: String] {
        guard !incidents.isEmpty else { return [:] }
        let pages = try await repo.query(Page.self).where { $0.incidentId.in(incidents) }.orderBy(\.createdAt, .asc).all()
        guard !pages.isEmpty else { return [:] }
        let users = try await repo.query(User.self).where { $0.id.in(Array(Set(pages.map(\.userId)))) }.all()
        var names: [UUID: String] = [:]
        for page in pages where names[page.incidentId] == nil {
            names[page.incidentId] = users.first { $0.id == page.userId }?.displayName
        }
        return names
    }

    static func members(byPlace places: [UUID: Int]) throws -> [UUID] {
        guard Set(places.values).count == places.count else {
            throw problem("members", "Give each person a different place")
        }
        return places.sorted { $0.value < $1.value }.map(\.key)
    }

    // MARK: - Inner workings

    func admin() throws -> Member {
        guard let member, member.can(.manageOnCall) else {
            throw NexusHTTPError(.forbidden, message: "Your role doesn't allow this")
        }
        return member
    }

    /// The organization's active members who act on incidents.
    private func candidates() async throws -> [Member] {
        let organizationId = organizationId
        let memberships = try await repo.query(Membership.self)
            .where { $0.organizationId == organizationId && $0.deactivatedAt.isNull() }
            .all()
            .filter { $0.role.can(.actOnIncident) }
        guard !memberships.isEmpty else { return [] }
        let users = try await repo.query(User.self).where { $0.id.in(memberships.map(\.userId)) }.all()
        return memberships.compactMap { membership in
            users.first { $0.id == membership.userId }.map { Member(user: $0, membership: membership) }
        }
    }

    /// Refuses the first of `members` who can't be on call, by name.
    private func checkEligible(_ members: [UUID], field: String = "members") async throws {
        let candidates = try await candidates()
        for id in members {
            guard let candidate = candidates.first(where: { $0.user.id == id }) else {
                let name = try await repo.get(User.self, id: id)?.displayName ?? "This person"
                throw Self.problem(field, "\(name) can't be on call: only active responders and admins can")
            }
            if candidate.user.phoneConfirmedAt == nil {
                throw Self.problem(field, "\(candidate.user.displayName) needs a confirmed phone number to be on call")
            }
        }
    }

    static func schedule(of organizationId: UUID, in repo: any Repo) async throws -> OnCallSchedule? {
        guard let rotation = try await repo.query(Rotation.self).where({ $0.organizationId == organizationId }).first() else {
            return nil
        }
        let rotationId = rotation.id
        let members = try await repo.query(RotationMember.self).where { $0.rotationId == rotationId }
            .orderBy(\.position, .asc).all()
        return OnCallSchedule(
            cadence: rotation.cadence, weekday: rotation.weekday, minute: rotation.minute,
            timeZone: TimeZone(identifier: rotation.timeZone) ?? TimeZone(identifier: defaultTimeZone)!,
            startsAt: rotation.startsAt, members: members.map(\.userId)
        )
    }

    /// `Calendar`'s weekdays, in English whatever the server's locale.
    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// "Mondays at 09:00, Europe/Paris", or "Daily at 09:00, Europe/Paris", for the audit log.
    static func handoff(of schedule: OnCallSchedule) -> String {
        let time = String(format: "%02d:%02d", schedule.minute / 60, schedule.minute % 60)
        let when = switch (schedule.cadence, schedule.weekday) {
        case let (.weekly, weekday?): "\(weekdays[weekday - 1])s at \(time)"
        default: "Daily at \(time)"
        }
        return "\(when), \(schedule.timeZone.identifier)"
    }

    static func problem(_ field: String, _ message: String) -> ValidationErrors {
        var errors = ValidationErrors()
        errors.add(field: field, message)
        return errors
    }
}

/// Who is on call now, in words: "Rex Alvarez", until "Mon 21 Dec, 09:00 CET".
struct OnCallHeadline: Sendable, Equatable {
    let name: String
    let until: String
}
