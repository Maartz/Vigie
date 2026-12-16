import Roost

let vigiePubSub = PubSub.inMemory()

@main
struct Vigie: RoostApp {
    /// Production's database is remote, so its connection must be encrypted: a DATABASE_URL
    /// without sslmode would connect in clear, or be refused (FRICTIONS #27).
    let database: Database? = Database.postgres(database: "vigie", tls: Roost.env == .prod ? .require : nil)

    /// Sessions live in their sealed cookie, so they survive a restart (FRICTIONS #32).
    /// Signing out still ends them: the session holds a token that logout deletes.
    let sessionStore: (any SessionStore)? = CookieSessionStore()

    /// Where logging in lands, unless `requireAuth()` kept the reader from another page.
    let signedInPath = "/monitors"

    var services: [any Service] {
        [
            // roost:services
        ]
    }

    var pubSub: (any RoostPubSub)? {
        vigiePubSub
    }

    /// Who has an incident's room open (`IncidentChannel`).
    var channels: ChannelRouter {
        ChannelRouter {
            on("incident:*", IncidentChannel.self)
        }
    }

    /// The socket of a logged-in browser: its user, and the repository its channels read.
    /// A channel has no connection to ask for one (FRICTIONS #61).
    func authenticateSocket(_ conn: Connection) async throws -> SocketAssigns {
        guard let user = conn.currentUser(User.self) else {
            throw ChannelError.unauthorized("Log in first")
        }
        return ["userID": user.id, "repo": conn.repo()]
    }

    /// The RoostMigrations plugin lists Migrations/: SQL first, then the Swift ones by ID.
    var migrations: MigrationRegistry? {
        .discovered
    }

    var jobs: (any RoostJobQueue)? {
        JobQueue.postgres(CheckMonitorJob.self, SendWebhookJob.self, CheckCertificateJob.self, EscalateIncidentJob.self, SendStatusMailJob.self)
    }

    var scheduledJobs: [ScheduledJobEntry] {
        [schedule(CheckAllMonitorsJob.self, parameters: .init(), cron: "* * * * *"),
         schedule(RetryMonitorAlertsJob.self, parameters: .init(), cron: "* * * * *"),
         schedule(EscalateOverdueIncidentsJob.self, parameters: .init(), cron: "* * * * *"),
         schedule(AnnounceHandoffsJob.self, parameters: .init(), cron: "* * * * *"),
         schedule(PruneChecksJob.self, parameters: .init(), cron: "0 3 * * *"),
         schedule(CheckAllCertificatesJob.self, parameters: .init(), cron: "* * * * *"),
         // 07:00 UTC on the 1st: last month's uptime report, to each organization's admins.
         schedule(MonthlyReportJob.self, parameters: .init(), cron: "0 7 1 * *")]
    }

    var layout: HTMLLayout? {
        { conn, title, content in LayoutView(conn: conn, title: title, content: content).render() }
    }

    var plugs: [Plug] {
        // browserPlugs(), without CSRF for /api/, whose clients send a token, not a cookie.
        [requestId(), roost_requestLogger(), roost_staticFiles()] + API.browserPlugs() + [
            fetchCurrentUser(), fetchCurrentOrganization(),
            // roost:plugs
        ]
    }

    /// The boundaries only: each area's routes are in Routes/.
    @RouteBuilder var routes: [Route] {
        scope("/auth") { authRoutes() }
        scope("/", through: [requireAuth(), fetchNowRail()]) {
            appRoutes()
            accountRoutes()
        }
        apiRoutes()
        publicRoutes()
    }
}
