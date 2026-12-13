import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("Deleting a monitor asks first, in a dialog, from the list and from its page")
func deletingAsksFirst() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let (ada, token) = try await AccountsContext(repo: repo).register(
            email: "ada@vigie.test", password: "a-long-password", organization: "Acme"
        )
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        let app = try await TestApp(Vigie.self, repository: repo)
        let browser = app.browser()
        await browser.signIn(ada, token: token)
        let dialog = "delete-dialog-\(shop.id)"

        for page in try await [browser.get("/monitors").text, browser.get("/monitors/\(shop.id)").text] {
            // The trash button only opens the dialog; the form that deletes is inside it.
            #expect(page.contains(#"type="button" commandfor="\#(dialog)" command="show-modal""#))
            let inside = try #require(page.firstMatch(of: try Regex(#"<dialog class="modal" id="\#(dialog)"[\s\S]*?</dialog>"#)))
            #expect(inside.0.contains("Delete Shop?"))
            #expect(inside.0.contains(#"name="_method" value="delete""#) || inside.0.contains(#"value="DELETE""#))
            #expect(inside.0.contains(#"command="close""#))
            #expect(page.components(separatedBy: #"type="submit">Delete monitor"#).count == 2)
        }
        await app.shutdown()
    }
}
