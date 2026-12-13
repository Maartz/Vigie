import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// The list's modal, as the page renders it, or nil if it opens none.
private func modal(_ page: TestResponse) throws -> String? {
    try page.text.firstMatch(of: Regex(#"<dialog class="modal[^"]*" id="monitors-modal"[\s\S]*</dialog>"#)).map { String($0.0) }
}

/// A live page bound to one reader's request, so that ESW's `LiveSession` can drive it
/// as the browser would. RoostTest has no live client: an event needs the page's stream
/// open, and `TestApp` can't hold it open (FRICTIONS #54).
private struct Connected<Page: LivePage>: Interactive {
    let page: Page
    let conn: Connection

    func mount(_ context: LiveContext) async throws -> Page.State { try await page.mount(conn, context: context) }
    func handleParams(_ location: LiveLocation, state: Page.State) async throws -> Page.State {
        try await page.handleParams(location, state: state, conn: conn)
    }
    func handleEvent(_ event: LiveEvent, state: Page.State) async throws -> Page.State {
        try await page.handleEvent(event, state: state, conn: conn)
    }
    func render(_ state: Page.State) -> ESWLiveRender { page.render(state) }
}

/// The list as `user` opens it at `url`, connected.
private func list(at url: String, as user: User, in organization: UUID, repo: any Repo) async throws -> LiveSession<Connected<MonitorsLive>> {
    let conn = Connection(request: HTTPRequest(method: .get, scheme: "http", authority: "vigie.test", path: url))
        .assign(RepositoryKey.self, value: repo)
        .setCurrentUser(user)
        .putSessionValue(OrganizationsContext.sessionKey, organization.uuidString)
    let session = try await LiveSession(view: Connected(page: MonitorsLive(), conn: conn), context: LiveContext(location: LiveLocation(url: url)))
    _ = try await session.connect()
    return session
}

@Test("The list opens a monitor, the new form and the edit form in a modal, from its URL")
func listOpensModalsFromItsURL() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, token) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let eve = try await makeUser("eve@vigie.test", in: repo)
        _ = try await makeOrganization("Globex", admin: eve, in: repo)
        let theirs = try await makeMonitor("Globex shop", for: eve, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)

        let list = try await browser.get("/monitors")
        #expect(try modal(list) == nil)
        #expect(list.text.contains(#"href="/monitors?peek=\#(shop.id)" esw-patch"#))
        #expect(list.text.contains(#"href="/monitors?new" esw-patch"#))

        // A monitor's card: the page's facts, its chart and incidents, then Edit and Delete.
        let peek = try #require(try await modal(browser.get("/monitors?peek=\(shop.id)")))
        #expect(peek.contains(#"esw-hook="Modal""#))
        #expect(peek.contains(#">Shop</h2>"#))
        #expect(peek.contains(#"href="/monitors/\#(shop.id)" esw-navigate aria-label="Open full page""#))
        #expect(peek.contains("Recent incidents"))
        #expect(peek.contains(#"id="latency-chart""#))
        #expect(peek.contains(#"href="/monitors?edit=\#(shop.id)" esw-patch>Edit"#))
        #expect(peek.contains(#"commandfor="peek-delete-\#(shop.id)" command="show-modal""#))

        let new = try #require(try await modal(browser.get("/monitors?new")))
        #expect(new.contains("New monitor"))
        #expect(new.contains(#"id="new-monitor""#))
        #expect(new.contains(#"esw-submit="save""#))
        #expect(new.contains(#"href="/monitors/new""#))

        let edit = try #require(try await modal(browser.get("/monitors?edit=\(shop.id)")))
        #expect(edit.contains("Edit Shop"))
        #expect(edit.contains(#"id="edit-monitor""#))
        #expect(edit.contains(#"value="Shop""#))
        #expect(edit.contains(#"href="/monitors/\#(shop.id)/edit""#))
        #expect(edit.contains(#"href="/monitors?peek=\#(shop.id)" esw-patch>Cancel"#))

        // A URL that opens nothing shows the list alone: an unknown id, nonsense, another
        // organization's monitor.
        for url in ["/monitors?peek=\(UUID())", "/monitors?peek=nonsense", "/monitors?edit=\(theirs.id)", "/monitors?peek=\(theirs.id)"] {
            let page = try await browser.get(url)
            #expect(page.status.code == 200, "\(url)")
            #expect(try modal(page) == nil, "\(url)")
            #expect(!page.text.contains("Globex shop"), "\(url)")
        }
        await app.shutdown()
    }
}

@Test("An observer opens a monitor's card, without Edit or Delete, and no form")
func observersOnlyLook() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let (olive, token) = try await AccountsContext(repo: repo).register(
            email: "olive@vigie.test", password: "a-long-password", organization: "Olive's own"
        )
        try await addMember(olive, to: acme, role: .observer, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(olive, token: token)
        _ = try await browser.post("/organizations/\(acme.id)/current", form: ["_csrf_token": csrf(browser.get("/monitors"))])

        let list = try await browser.get("/monitors")
        #expect(list.text.contains("Shop"))
        #expect(!list.text.contains("New monitor"))
        let peek = try #require(try await modal(browser.get("/monitors?peek=\(shop.id)")))
        #expect(peek.contains(#">Shop</h2>"#))
        #expect(!peek.contains("?edit="))
        #expect(!peek.contains("Delete"))
        #expect(try await modal(browser.get("/monitors?new")) == nil)
        #expect(try await modal(browser.get("/monitors?edit=\(shop.id)")) == nil)
        await app.shutdown()
    }
}

@Test("Saving a modal's form shows the monitor's card; closing takes the modal out of the URL")
func modalFormsSaveThenShowTheMonitor() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let context = try await monitors(of: ada, in: repo)
        func open(_ url: String) async throws -> LiveSession<Connected<MonitorsLive>> {
            try await list(at: url, as: ada, in: acme.id, repo: repo)
        }
        let fields = ["kind": "http", "url": "https://api.example.com", "periodMinutes": "60", "webhookUrl": ""]
        func values(_ name: String, _ fields: [String: String] = fields) -> [String: [String]] {
            fields.merging(["name": name]) { $1 }.mapValues { [$0] }
        }

        // A form with an error stays open, says why, and creates nothing.
        let new = try await open("/monitors?new")
        let invalid = try await new.handle(LiveEvent(name: "save", values: values("")))
        #expect(invalid.navigation == nil)
        #expect(await new.html.contains(#"id="monitors-modal""#))
        #expect(await new.html.contains("New monitor"))
        #expect(try await context.list().count == 1)

        // Saved, the modal shows the new monitor's card, and the list has it.
        let created = try await new.handle(LiveEvent(name: "save", values: values("API")))
        let api = try #require(try await context.list().first { $0.name == "API" })
        #expect(created.navigation == LiveNavigation(kind: .patch, url: "/monitors?peek=\(api.id)"))
        #expect(await new.html.contains(#">API</h2>"#))
        #expect(await new.html.contains("Recent incidents"))

        let edit = try await open("/monitors?edit=\(shop.id)")
        let edited = try await edit.handle(LiveEvent(name: "save", values: values("Shop v2", ["kind": "http", "url": shop.url, "webhookUrl": ""])))
        #expect(edited.navigation == LiveNavigation(kind: .patch, url: "/monitors?peek=\(shop.id)"))
        #expect(try await repo.get(Monitor.self, id: shop.id)?.name == "Shop v2")
        #expect(await edit.html.contains(#">Shop v2</h2>"#))

        // Escape closes the dialog in the browser; the page then drops it from the URL.
        let peek = try await open("/monitors?peek=\(shop.id)")
        let closed = try await peek.handle(LiveEvent(name: "close-modal"))
        #expect(closed.navigation == LiveNavigation(kind: .patch, url: "/monitors"))
        #expect(await !peek.html.contains(#"id="monitors-modal""#))

        // Deleting from the card closes it.
        let card = try await open("/monitors?peek=\(api.id)")
        let deleted = try await card.handle(LiveEvent(name: "delete", values: ["id": [api.id.uuidString]]))
        #expect(deleted.navigation == LiveNavigation(kind: .patch, url: "/monitors"))
        #expect(await !card.html.contains(#"id="monitors-modal""#))
        #expect(try await repo.get(Monitor.self, id: api.id) == nil)
    }
}
