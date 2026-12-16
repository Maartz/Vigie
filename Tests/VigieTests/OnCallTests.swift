import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("Without a provider, a text lands in the outbox")
func outboxKeepsTexts() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        try await Texts.sender(repo: repo).send(to: "+33612345678", body: "Hi")
        let texts = try await repo.query(TextMessage.self).all()
        #expect(texts.count == 1)
        #expect(texts.first?.direction == .outgoing)
        #expect(texts.first?.phone == "+33612345678")
        #expect(texts.first?.body == "Hi")
    }
}

@Test("A text is plain ASCII: accents go, typographic punctuation becomes ASCII, the rest a question mark")
func textsBecomeASCII() {
    #expect(Texts.ascii("Léa’s café — prod…") == "Lea's cafe - prod...")
    #expect(Texts.ascii("漢") == "?")
    #expect(Texts.ascii("Payments webhooks is down") == "Payments webhooks is down")
}

@Test("/dev/texts shows each number's texts, and a reply there comes in from that phone")
func devTextsPage() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let accounts = AccountsContext(repo: repo)
        let (ada, token) = try await accounts.register(email: "ada@vigie.test", password: "a-long-password", organization: "Acme")
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        let empty = try await browser.get("/dev/texts")
        #expect(empty.status == .ok)
        #expect(empty.text.contains("No text yet"))

        try await Texts.sender(repo: repo).send(to: "+33612345678", body: "Vigie code: 123456.")
        let page = try await browser.get("/dev/texts")
        #expect(page.text.contains(#"id="to-33612345678""#))
        #expect(page.text.contains("Vigie code: 123456."))

        let reply = try await browser.post("/dev/texts/reply", form: ["phone": "+33612345678", "body": " 1 ", "_csrf_token": csrf(page)])
        #expect(reply.header("Location") == "/dev/texts#to-33612345678")
        let incoming = try await repo.query(TextMessage.self).where { $0.direction == TextMessage.Direction.incoming }.all()
        #expect(incoming.map(\.phone) == ["+33612345678"])
        #expect(incoming.map(\.body) == ["1"])
        #expect(try await browser.get("/dev/texts").text.contains(#"<li class="from-phone">"#))
        await app.shutdown()
    }
}

@Test("Production has no /dev/texts")
func noDevTextsInProduction() {
    // TestApp always runs as test, so this reads the routes themselves.
    let production = Roost.$environmentOverride.withValue(.prod) { appRoutes() }
    #expect(!production.contains { $0.path.hasPrefix("/dev/") })
    #expect(appRoutes().contains { $0.path == "/dev/texts" })
}

// MARK: - The rotation

/// Ada administers Acme. Rex, Sam and Léa respond, each with a confirmed number unless
/// `phones` is false. Owen only observes.
struct OnCallTeam {
    let ada: User, rex: User, sam: User, lea: User, owen: User
    let organization: Organization

    init(phones: Bool = true, in repo: any Repo) async throws {
        ada = try await makeUser("ada@acme.test", in: repo)
        organization = try await makeOrganization("Acme", admin: ada, in: repo)
        var people: [User] = []
        for (email, name) in [("rex@acme.test", "Rex Alvarez"), ("sam@acme.test", "Sam Okafor"), ("lea@acme.test", "Léa Martin")] {
            var user = try await makeUser(email, in: repo)
            user = try await repo.update(User.self, id: user.id, Changes<User>().setting(\.name, to: name))
            if phones {
                let phone = "+3361000000\(people.count)"
                user = try await repo.update(
                    User.self, id: user.id, Changes<User>().setting(\.phone, to: phone).setting(\.phoneConfirmedAt, to: Date.now)
                )
            }
            try await addMember(user, to: organization, role: .responder, in: repo)
            people.append(user)
        }
        (rex, sam, lea) = (people[0], people[1], people[2])
        owen = try await makeUser("owen@acme.test", in: repo)
        try await addMember(owen, to: organization, role: .observer, in: repo)
    }

    func onCall(as user: User, in repo: any Repo) async throws -> OnCallContext {
        try OnCallContext(member: #require(try await Member.of(user, in: organization.id, repo: repo)), repo: repo)
    }
}

private let paris = "Europe/Paris"

@Test("Only admins save the rotation, and the audit log keeps who did")
func rotationSavedByAdminsOnly() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let members = [acme.rex.id, acme.sam.id, acme.lea.id]
        await #expect(throws: NexusHTTPError.self) {
            try await acme.onCall(as: acme.rex, in: repo)
                .save(cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: members)
        }
        #expect(try await OnCallContext(organizationId: acme.organization.id, repo: repo).schedule() == nil)

        try await acme.onCall(as: acme.ada, in: repo)
            .save(cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: members)
        let schedule = try #require(try await acme.onCall(as: acme.owen, in: repo).schedule())
        #expect(schedule.members == members)
        #expect(schedule.cadence == .weekly && schedule.weekday == 2 && schedule.minute == 540)
        #expect(schedule.timeZone.identifier == paris)

        let event = try #require(try await AuditLog.events(of: acme.organization.id, in: repo).first)
        #expect(event.action == "on_call.rotation_saved")
        #expect(event.actorEmail == "ada@acme.test")
        #expect(event.details.contains(#""handoff":"Mondays at 09:00, Europe/Paris""#))
        #expect(event.details.contains(#""members":"rex@acme.test, sam@acme.test, lea@acme.test""#))

        try await acme.onCall(as: acme.ada, in: repo).removeRotation()
        #expect(try await acme.onCall(as: acme.ada, in: repo).schedule() == nil)
        #expect(try await repo.query(RotationMember.self).all().isEmpty)
    }
}

@Test("On call takes an active responder or admin with a confirmed number")
func rotationNeedsConfirmedPhones() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(phones: false, in: repo)
        let admin = try await acme.onCall(as: acme.ada, in: repo)
        #expect(try await admin.eligible().isEmpty)
        let noPhone = await #expect(throws: ValidationErrors.self) {
            try await admin.save(cadence: .daily, weekday: nil, minute: 540, timeZone: paris, members: [acme.rex.id])
        }
        #expect(noPhone?.fieldErrors["members"] == ["Rex Alvarez needs a confirmed phone number to be on call"])

        let observer = await #expect(throws: ValidationErrors.self) {
            try await admin.save(cadence: .daily, weekday: nil, minute: 540, timeZone: paris, members: [acme.owen.id])
        }
        #expect(observer?.fieldErrors["members"] == ["owen@acme.test can't be on call: only active responders and admins can"])

        _ = try await repo.update(
            User.self, id: acme.sam.id, Changes<User>().setting(\.phone, to: "+33610000009").setting(\.phoneConfirmedAt, to: Date.now)
        )
        #expect(try await admin.eligible().map(\.name) == ["Sam Okafor"])
    }
}

@Test("The rotation's rule is checked: a day for a weekly one, a time, a time zone, each person once")
func rotationRuleChecked() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let admin = try await acme.onCall(as: acme.ada, in: repo)
        let errors = await #expect(throws: ValidationErrors.self) {
            try await admin.save(
                cadence: .weekly, weekday: nil, minute: 1440, timeZone: "Mars/Olympus", members: [acme.rex.id, acme.rex.id]
            )
        }
        #expect(errors?.fieldErrors == [
            "weekday": ["Pick a day"], "minute": ["Pick a time"], "time_zone": ["Pick a time zone"],
            "members": ["Give each person a different place"],
        ])
    }
}

@Test("Reordering the rotation keeps whoever is on call now")
func rotationEditKeepsWhoIsOnCall() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let admin = try await acme.onCall(as: acme.ada, in: repo)
        let monday = try Date("2027-01-04T08:00:00Z", strategy: .iso8601)
        try await admin.save(
            cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: [acme.rex.id, acme.sam.id, acme.lea.id],
            now: monday
        )
        // A week later, Sam is on call.
        let later = monday.addingTimeInterval(8 * 86400)
        #expect(try await admin.schedule()?.shift(at: later)?.member == acme.sam.id)

        try await admin.save(
            cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: [acme.lea.id, acme.sam.id, acme.rex.id],
            now: later
        )
        let schedule = try #require(try await admin.schedule())
        #expect(schedule.shifts(from: later, count: 3).map(\.member) == [acme.sam.id, acme.rex.id, acme.lea.id])
        #expect(try await repo.query(Rotation.self).all().count == 1)
    }
}

@Test("The On-call tab shows who is on call, until when, and who comes next")
func onCallTabShowsWhoIsOnCall() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        func open(as user: User, at url: String = "/organization/on-call") async throws -> LiveSession<Connected<OrganizationLive>> {
            try await connect(OrganizationLive(), at: url, as: user, in: acme.organization.id, repo: repo)
        }
        let before = try await open(as: acme.owen)
        #expect(await before.html.contains(#"<a href="/organization/on-call" aria-current="page" esw-patch>On-call</a>"#))
        #expect(await before.html.contains("None: every responder gets every alert by mail."))
        #expect(await !before.html.contains("On call now"))

        try await acme.onCall(as: acme.ada, in: repo)
            .save(cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: [acme.rex.id, acme.sam.id, acme.lea.id])
        let page = try await open(as: acme.owen)
        let html = await page.html
        #expect(html.contains("On call now"))
        #expect(html.contains("<strong>Rex Alvarez</strong>"))
        #expect(html.contains("until "))
        // The next 14 days: a row for each of them, and each day in words.
        for name in ["Rex Alvarez", "Sam Okafor", "Léa Martin"] {
            #expect(html.contains(#"<span class="tl-name">\#(name)</span>"#))
        }
        #expect(html.contains(#"aria-label="Who is on call, day by day""#))
        #expect(html.contains("Mondays at 09:00, Europe/Paris"))
        // An observer reads it, and changes nothing.
        #expect(!html.contains("/organization/on-call?rotation"))
        #expect(await !(try await open(as: acme.owen, at: "/organization/on-call?rotation")).html.contains("Who, in turn"))
    }
}

@Test("In the modal, an admin gives each person a place, or none")
func rotationModalPlacesPeople() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let admin = try await connect(
            OrganizationLive(), at: "/organization/on-call?rotation", as: acme.ada, in: acme.organization.id, repo: repo
        )
        let modal = await admin.html
        #expect(modal.contains("Set up the rotation"))
        #expect(modal.contains("Who, in turn"))
        // A new rotation starts with everyone eligible, by name.
        #expect(modal.contains(#"<option value="1" selected>1</option>"#))

        func save(_ places: [UUID: String]) async throws -> LiveUpdate {
            var values: [String: [String]] = ["cadence": ["weekly"], "weekday": ["2"], "minute": ["09:00"], "time_zone": [paris]]
            for user in [acme.rex, acme.sam, acme.lea] {
                values["place-\(user.id)"] = [places[user.id] ?? ""]
            }
            return try await admin.handle(LiveEvent(name: "save-rotation", values: values))
        }
        _ = try await save([acme.rex.id: "1", acme.sam.id: "1"])
        #expect(await admin.html.contains("Give each person a different place"))
        _ = try await save([:])
        #expect(await admin.html.contains("Put someone on call, or remove the rotation"))

        let saved = try await save([acme.rex.id: "2", acme.sam.id: "1"])
        #expect(saved.navigation == LiveNavigation(kind: .patch, url: "/organization/on-call"))
        #expect(try await acme.onCall(as: acme.ada, in: repo).schedule()?.members == [acme.sam.id, acme.rex.id])
        #expect(await admin.html.contains("<strong>Sam Okafor</strong>"))

        _ = try await admin.handle(LiveEvent(name: LiveLocation.paramsEvent, values: ["url": ["/organization/on-call?remove-rotation"]]))
        #expect(await admin.html.contains("Remove the rotation?"))
        _ = try await admin.handle(LiveEvent(name: "remove-rotation"))
        #expect(try await acme.onCall(as: acme.ada, in: repo).schedule() == nil)
        #expect(await admin.html.contains("None: every responder gets every alert by mail."))
    }
}

// MARK: - Covers

/// Acme with Rex, Sam and Léa in a weekly rotation, Mondays at 09:00 in Paris.
private func rotating(_ acme: OnCallTeam, in repo: any Repo) async throws {
    try await acme.onCall(as: acme.ada, in: repo)
        .save(cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: [acme.rex.id, acme.sam.id, acme.lea.id])
}

@Test("A responder covers a shift themselves; an admin puts anyone eligible on call; an observer can't")
func respondersCoverOnlyThemselves() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        try await rotating(acme, in: repo)
        let start = Date.now.addingTimeInterval(3600), end = Date.now.addingTimeInterval(5 * 3600)
        let rex = try await acme.onCall(as: acme.rex, in: repo)
        await #expect(throws: NexusHTTPError.self) {
            try await rex.cover(by: acme.sam.id, from: start, to: end)
        }
        await #expect(throws: NexusHTTPError.self) {
            try await acme.onCall(as: acme.owen, in: repo).cover(by: acme.owen.id, from: start, to: end)
        }
        try await rex.cover(by: acme.rex.id, from: start, to: end)
        try await acme.onCall(as: acme.ada, in: repo).cover(by: acme.lea.id, from: start, to: end)
        let covers = try await rex.covers(from: .now)
        #expect(Set(covers.map(\.userId)) == [acme.rex.id, acme.lea.id])
        #expect(covers.first { $0.userId == acme.lea.id }?.createdBy == acme.ada.id)

        // Lea's cover, newer, is the one that holds once both start.
        #expect(try await rex.now(at: start.addingTimeInterval(60))?.user == acme.lea.id)

        let added = try await repo.query(AuditEvent.self).where { $0.action == "on_call.cover_added" }.all()
        #expect(added.count == 2)
        #expect(added.contains { $0.details.contains(#""covers":"lea@acme.test""#) })
    }
}

@Test("Its author, the person covering or an admin removes a cover, nobody else")
func coverRemovedByAuthorCovererOrAdmin() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        try await rotating(acme, in: repo)
        let start = Date.now.addingTimeInterval(3600), end = Date.now.addingTimeInterval(5 * 3600)
        let admin = try await acme.onCall(as: acme.ada, in: repo)
        try await admin.cover(by: acme.sam.id, from: start, to: end)
        let forSam = try #require(try await admin.covers(from: .now).first)
        await #expect(throws: NexusHTTPError.self) {
            try await acme.onCall(as: acme.lea, in: repo).removeCover(forSam.id)
        }
        try await acme.onCall(as: acme.sam, in: repo).removeCover(forSam.id)

        try await acme.onCall(as: acme.rex, in: repo).cover(by: acme.rex.id, from: start, to: end)
        let rexOwn = try #require(try await admin.covers(from: .now).first)
        try await admin.removeCover(rexOwn.id)
        #expect(try await admin.covers(from: .now).isEmpty)
        #expect(try await repo.query(AuditEvent.self).where { $0.action == "on_call.cover_removed" }.all().count == 2)
    }
}

@Test("A cover ends after it starts, and later than now")
func coverNeedsEndAfterStart() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        try await rotating(acme, in: repo)
        let rex = try await acme.onCall(as: acme.rex, in: repo)
        let start = Date.now.addingTimeInterval(3600)
        let backwards = await #expect(throws: ValidationErrors.self) {
            try await rex.cover(by: acme.rex.id, from: start, to: start.addingTimeInterval(-60))
        }
        #expect(backwards?.fieldErrors == ["ends_at": ["End after the start"]])
        let past = await #expect(throws: ValidationErrors.self) {
            try await rex.cover(by: acme.rex.id, from: Date.now.addingTimeInterval(-7200), to: Date.now.addingTimeInterval(-3600))
        }
        #expect(past?.fieldErrors == ["ends_at": ["End it later than now"]])
        let blank = await #expect(throws: ValidationErrors.self) {
            try await rex.cover(by: acme.rex.id, from: nil, to: nil)
        }
        #expect(blank?.fieldErrors == ["starts_at": ["Pick when it starts"], "ends_at": ["Pick when it ends"]])
    }
}

@Test("The cover modal reads its times in the rotation's zone, and the tab lists the cover")
func coverTimesReadInRotationZone() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        try await rotating(acme, in: repo)
        #expect(OnCallContext.parseField("2030-12-17T18:00", in: TimeZone(identifier: paris)!)
            == (try Date("2030-12-17T17:00:00Z", strategy: .iso8601)))

        let page = try await connect(
            OrganizationLive(), at: "/organization/on-call?cover", as: acme.sam, in: acme.organization.id, repo: repo
        )
        #expect(await page.html.contains("Times in Europe/Paris, the rotation"))
        // A responder covers as themselves: no one to pick.
        #expect(await !page.html.contains("Who covers"))
        _ = try await page.handle(LiveEvent(name: "cover", values: ["starts_at": ["2030-12-17T18:00"], "ends_at": ["2030-12-17T17:00"]]))
        #expect(await page.html.contains("End after the start"))
        let saved = try await page.handle(LiveEvent(name: "cover", values: ["starts_at": ["2030-12-17T18:00"], "ends_at": ["2030-12-18T08:00"]]))
        #expect(saved.navigation == LiveNavigation(kind: .patch, url: "/organization/on-call"))

        let cover = try #require(try await repo.query(OnCallCover.self).first())
        #expect(cover.startsAt == (try Date("2030-12-17T17:00:00Z", strategy: .iso8601)))
        #expect(cover.endsAt == (try Date("2030-12-18T07:00:00Z", strategy: .iso8601)))
        let html = await page.html
        #expect(html.contains(#"<span class="cover-who">Sam Okafor for "#))
        #expect(html.contains("Tue 17 Dec, 18:00 to Wed 18 Dec, 08:00 CET"))
        _ = try await page.handle(LiveEvent(name: "remove-cover", values: ["id": [cover.id.uuidString]]))
        #expect(try await repo.query(OnCallCover.self).all().isEmpty)
    }
}

@Test("While a cover runs, the tab says who covers for whom")
func onCallTabShowsCover() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        try await rotating(acme, in: repo)
        try await acme.onCall(as: acme.lea, in: repo)
            .cover(by: acme.lea.id, from: Date.now.addingTimeInterval(-60), to: Date.now.addingTimeInterval(3600))
        let page = try await connect(OrganizationLive(), at: "/organization/on-call", as: acme.owen, in: acme.organization.id, repo: repo)
        let html = await page.html
        #expect(html.contains("<strong>Léa Martin</strong>"))
        #expect(html.contains("covering for Rex Alvarez"))
        // An observer covers nobody, and removes no cover.
        #expect(!html.contains("Cover a shift"))
        #expect(!html.contains(#"esw-click="remove-cover""#))
    }
}

// MARK: - The channel

@Test("Admins set the on-call channel; it takes an https URL, and shows only its host")
func channelSetByAdmins() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        await #expect(throws: NexusHTTPError.self) {
            try await acme.onCall(as: acme.rex, in: repo).setChannel("https://hooks.slack.com/services/T0/B0/secret")
        }
        let admin = try await acme.onCall(as: acme.ada, in: repo)
        let refused = await #expect(throws: ValidationErrors.self) {
            try await admin.setChannel("hooks.slack.com/services/T0/B0/secret")
        }
        #expect(refused?.fieldErrors["url"] == ["Paste the webhook's https:// URL"])
        try await admin.setChannel(" https://hooks.slack.com/services/T0/B0/secret ")
        #expect(try await repo.get(Organization.self, id: acme.organization.id)?.onCallWebhookUrl == "https://hooks.slack.com/services/T0/B0/secret")

        let page = try await connect(OrganizationLive(), at: "/organization/on-call", as: acme.owen, in: acme.organization.id, repo: repo)
        #expect(await page.html.contains("hooks.slack.com"))
        #expect(await !page.html.contains("secret"))
        let event = try #require(try await AuditLog.events(of: acme.organization.id, in: repo).first)
        #expect(event.action == "on_call.channel_changed")
        #expect(!event.details.contains("secret"))

        // The modal never puts the saved URL back in its field: only its host shows.
        let modal = try await connect(OrganizationLive(), at: "/organization/on-call?channel", as: acme.ada, in: acme.organization.id, repo: repo)
        #expect(await modal.html.contains("Vigie posts to <span class=\"mono\">hooks.slack.com</span> now."))
        #expect(await !modal.html.contains("secret"))

        try await admin.setChannel("")
        #expect(try await repo.get(Organization.self, id: acme.organization.id)?.onCallWebhookUrl == nil)
    }
}

@Test("The channel hears each handoff once, covers included, and each cover added or removed")
func channelHearsHandoffsAndCovers() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let monday = try Date("2027-01-04T08:00:00Z", strategy: .iso8601)
        try await acme.onCall(as: acme.ada, in: repo).save(
            cadence: .weekly, weekday: 2, minute: 540, timeZone: paris, members: [acme.rex.id, acme.sam.id], now: monday
        )
        try await acme.onCall(as: acme.ada, in: repo).setChannel("https://discord.com/api/webhooks/1/secret")
        let jobs = InMemoryJobQueue(runInline: false)
        func posted() -> [String] {
            jobs.pending(SendWebhookJob.self).map(\.parameters.text)
        }

        try await OnCallContext.announceHandoffs(at: monday.addingTimeInterval(3600), repo: repo, jobs: jobs)
        try await OnCallContext.announceHandoffs(at: monday.addingTimeInterval(7200), repo: repo, jobs: jobs)
        #expect(posted() == ["Rex Alvarez is on call until Mon 11 Jan, 09:00 CET."])

        // A week later Sam takes over, after Rex.
        try await OnCallContext.announceHandoffs(at: monday.addingTimeInterval(7 * 86400 + 60), repo: repo, jobs: jobs)
        #expect(posted().last == "Sam Okafor is on call until Mon 18 Jan, 09:00 CET, after Rex Alvarez.")

        // Rex covers Sam for a night: the cover is posted when added, and its start is a handoff.
        let start = Date.now.addingTimeInterval(3600), end = Date.now.addingTimeInterval(5 * 3600)
        let rex = OnCallContext(member: try #require(try await Member.of(acme.rex, in: acme.organization.id, repo: repo)), repo: repo, jobs: jobs)
        try await rex.cover(by: acme.rex.id, from: start, to: end)
        #expect(posted().last?.hasPrefix("Rex Alvarez covers ") == true)
        #expect(posted().last?.hasSuffix(". Added by Rex Alvarez.") == true)
        let cover = try #require(try await rex.covers(from: .now).first)
        try await rex.removeCover(cover.id)
        #expect(posted().last?.hasPrefix("Rex Alvarez no longer covers ") == true)
        #expect(posted().last?.hasSuffix(". Removed by Rex Alvarez.") == true)
        #expect(jobs.pending(SendWebhookJob.self).allSatisfy { $0.parameters.url == "https://discord.com/api/webhooks/1/secret" })
    }
}

@Test("The monitors page says who is on call, and until when")
func monitorsPageSaysWhoIsOnCall() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let acme = try await OnCallTeam(in: repo)
        let list = try await connect(MonitorsLive(), at: "/monitors", as: acme.owen, in: acme.organization.id, repo: repo)
        #expect(await !list.html.contains("On call:"))
        try await rotating(acme, in: repo)
        let after = try await connect(MonitorsLive(), at: "/monitors", as: acme.owen, in: acme.organization.id, repo: repo)
        #expect(await after.html.contains(#"On call: <a href="/organization/on-call">Rex Alvarez</a>"#))
    }
}

@Test("A cover can start in the hour the clocks skip: it moves on by the gap")
func coverTimeInSkippedHour() throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    // 28 March 2027, 02:00 CET jumps to 03:00 CEST.
    #expect(OnCallContext.parseField("2027-03-28T02:30", in: zone) == (try Date("2027-03-28T01:30:00Z", strategy: .iso8601)))
    #expect(OnCallContext.parseField("2027-03-28T01:30", in: zone) == (try Date("2027-03-28T00:30:00Z", strategy: .iso8601)))
    #expect(OnCallContext.parseField("2027-02-30T10:00", in: zone) == nil)
    #expect(OnCallContext.parseField("2027-03-28T25:00", in: zone) == nil)
    #expect(OnCallContext.parseField("tomorrow", in: zone) == nil)
}
