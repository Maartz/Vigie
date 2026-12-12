import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

@Test("A monitor's badge is a public SVG image of its status and uptime, cached for a minute")
func badge() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let owner = try await makeUser("owner@vigie.test", in: repo)
        let blog = try await makeMonitor("Blog", for: owner, in: repo)
        try await CheckMonitorJob.record("up", latency: 42, for: blog, repo: repo, mailer: TestDelivery())
        let app = try await TestApp(Vigie.self, repository: repo)

        // No session: a README fetches it as anyone.
        let response = try await app.get("/badge/\(blog.id)")
        #expect(response.status.code == 200)
        #expect(response.header(.contentType) == "image/svg+xml")
        #expect(response.header(.cacheControl) == "public, max-age=60")
        // A browser draws an SVG served on its own only under this exact namespace: http, not https.
        #expect(response.text.contains(#"<svg xmlns="http://www.w3.org/2000/svg""#))
        #expect(response.text.contains("<title>Blog: up 100.0%</title>"))

        #expect(try await app.get("/badge/\(UUID())").status.code == 404)
        #expect(try await app.get("/badge/not-an-id").status.code == 404)
        await app.shutdown()
    }
}
