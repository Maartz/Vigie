import Foundation
import Roost
import RoostTest
import Testing
@testable import Vigie

/// A socket of `user`, as `authenticateSocket` makes it.
private func socket(of user: User?, repo: any Repo) async throws -> (TestApp<Vigie>, TestChannelSocket) {
    var assigns: SocketAssigns = ["repo": repo]
    assigns["userID"] = user?.id.uuidString
    let app = try await TestApp(Vigie.self, assigns: assigns, repository: repo)
    return try await (app, app.connectSocket("/socket"))
}

private func metas(_ payload: ChannelPayload, _ user: User) -> [[String: any Sendable]] {
    (payload[user.id.uuidString] as? [String: any Sendable])?["metas"] as? [[String: any Sendable]] ?? []
}

@Test("A member joins the room's channel and shows among those present, with their role")
func membersJoinAndAreTracked() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        try await addMember(rex, to: acme, role: .responder, external: true, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        var outage = Incident()
        outage.monitorId = shop.id
        outage.startedAt = .now
        let incident = try await repo.insert(outage)
        let topic = "incident:\(incident.id)"

        let (rexApp, rexSocket) = try await socket(of: rex, repo: repo)
        #expect(try await rexSocket.join(topic).status == "ok")
        let state = try await rexSocket.receive(event: "presence_state")
        let rexMeta = try #require(metas(state, rex).first)
        #expect(rexMeta["email"] as? String == "rex@vigie.test")
        #expect(rexMeta["role"] as? String == "responder")
        #expect(rexMeta["external"] as? Bool == true)

        // Ada comes in: Rex's page hears it.
        let (adaApp, adaSocket) = try await socket(of: ada, repo: repo)
        #expect(try await adaSocket.join(topic).status == "ok")
        let diff = try await rexSocket.receive(event: "presence_diff")
        let joins = try #require(diff["joins"] as? ChannelPayload)
        #expect(metas(joins, ada).first?["role"] as? String == "admin")
        await rexApp.shutdown()
        await adaApp.shutdown()
    }
}

@Test("The channel refuses a stranger, a deactivated member, and a socket without a user")
func strangersAreRefused() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let ada = try await makeUser("ada@vigie.test", in: repo)
        let acme = try await makeOrganization("Acme", admin: ada, in: repo)
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let rexs = try await addMember(rex, to: acme, role: .responder, in: repo).id
        let eve = try await makeUser("eve@vigie.test", in: repo)
        _ = try await makeOrganization("Initech", admin: eve, in: repo)
        let shop = try await makeMonitor("Shop", for: ada, in: repo)
        var outage = Incident()
        outage.monitorId = shop.id
        outage.startedAt = .now
        let topic = try await "incident:\(repo.insert(outage).id)"
        try await MembersContext(member: #require(Member.of(ada, in: acme.id, repo: repo)), repo: repo)
            .deactivate(rexs, reason: "Contract ended")

        for user in [eve, rex, nil] as [User?] {
            let (app, socket) = try await socket(of: user, repo: repo)
            await #expect(throws: ChannelError.self) { _ = try await socket.join(topic) }
            await app.shutdown()
        }
    }
}

@Test("A socket carries its browser's user and repository, and needs a logged-in user")
func socketsAreAuthenticated() async throws {
    try await withTestDatabase(Vigie.self) { repo in
        let rex = try await makeUser("rex@vigie.test", in: repo)
        let anonymous = Connection(request: HTTPRequest(method: .get, scheme: "http", authority: "vigie.test", path: "/socket/websocket"))
            .assign(RepositoryKey.self, value: repo)
        await #expect(throws: ChannelError.self) { _ = try await Vigie().authenticateSocket(anonymous) }
        let assigns = try await Vigie().authenticateSocket(anonymous.setCurrentUser(rex))
        #expect(assigns["userID"] as? String == rex.id.uuidString)
        #expect(assigns["repo"] is any Repo)
    }
}
