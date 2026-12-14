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
        return ["userID": user.id.uuidString, "repo": conn.repo()]
    }

    var migrations: MigrationRegistry? {
        MigrationRegistry {
            SQLMigrations(bundle: .module, directory: "SQL")
            CreateIncidents()
            AddWebhookUrlToMonitors()
            AddHeartbeatToMonitors()
            CreateMonitorAlerts()
            CreateMonitorCertificates()
            CreateOrganizations()
            CreateAuditEvents()
            CreateInvitations()
            ArchiveMonitors()
            CreateIncidentEntries()
            // roost:migrations
        }
    }

    var jobs: (any RoostJobQueue)? {
        JobQueue.postgres(CheckMonitorJob.self, SendWebhookJob.self, CheckCertificateJob.self)
    }

    var scheduledJobs: [ScheduledJobEntry] {
        [schedule(CheckAllMonitorsJob.self, parameters: .init(), cron: "* * * * *"),
         schedule(RetryMonitorAlertsJob.self, parameters: .init(), cron: "* * * * *"),
         schedule(PruneChecksJob.self, parameters: .init(), cron: "0 3 * * *"),
         schedule(CheckAllCertificatesJob.self, parameters: .init(), cron: "* * * * *"),
         // 07:00 UTC on the 1st: last month's uptime report, to each organization's admins.
         schedule(MonthlyReportJob.self, parameters: .init(), cron: "0 7 1 * *")]
    }

    var layout: HTMLLayout? {
        { conn, title, content in LayoutView(conn: conn, title: title, content: content).render() }
    }

    var plugs: [Plug] {
        [requestId(), roost_requestLogger(), roost_staticFiles()] + browserPlugs() + [
            fetchCurrentUser(), fetchCurrentOrganization(),
            // roost:plugs
        ]
    }

    @RouteBuilder var routes: [Route] {
        scope("/auth") { authRoutes() }
        scope("/", through: [requireAuth()]) {
            resources("/monitors", MonitorController.self)
            live("/monitors", MonitorsLive(), title: "Monitors")
            live("/monitors/:id", MonitorLive(), title: "Monitor")
            live("/incidents/:id", IncidentLive(), title: "Incident")
            GET("/incidents/:id/postmortem", IncidentController.self, .postmortem)
            GET("/incidents/:id/postmortem.md", IncidentController.self, .markdown)
            live("/audit", AuditLive(), title: "Audit Log")
            GET("/audit/export.csv", AuditController.self, .export)
            GET("/reports", ReportController.self, .index)
            GET("/reports/:month", ReportController.self, .show)
            live("/organization", OrganizationLive(), title: "Organization")
            POST("/organizations") { conn in
                guard let user = conn.currentUser(User.self) else {
                    throw NexusHTTPError(.unauthorized, message: "Sign in first")
                }
                do {
                    let (organization, _) = try await OrganizationsContext(repo: conn.repo())
                        .create(name: conn.bodyParams["name"] ?? "", admin: user)
                    return conn.putSessionValue(OrganizationsContext.sessionKey, organization.id.uuidString)
                        .putFlash(.info, "You're now working in \(organization.name)")
                        .redirect(to: "/monitors")
                } catch let errors as ValidationErrors {
                    let message = errors.fieldErrors.values.flatMap { $0 }.joined(separator: ". ")
                    return conn.putFlash(.error, message).redirect(to: "/organization?new")
                }
            }
            POST("/invitations/:token", InvitationController.self, .accept)
            POST("/organizations/:id/current") { conn in
                guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)),
                      try await Member.of(conn, in: id) != nil
                else {
                    throw NexusHTTPError(.notFound, message: "No organization here")
                }

                return conn.putSessionValue(OrganizationsContext.sessionKey, id.uuidString).redirect(to: "/monitors")
            }
        }
        // Anyone with the link reads the invitation; joining needs to be logged in.
        GET("/invitations/:token", InvitationController.self, .show)
        live("/status/:id", StatusLive(), title: "Status")
        GET("/", PageController.self, .home)
        // For the host's health check: answers only when the database does.
        GET("/health") { conn in
            try await conn.repo().executeRawSQL("SELECT 1")
            return conn.text("ok")
        }
        GET("/ping/:token") { conn in
            let token = conn.params["token"] ?? ""
            guard try await UptimeContext(conn).ping(token: token) != nil else { throw NexusHTTPError(.notFound, message: "No heartbeat here") }
            return conn.text("ok")
        }
        GET("/badge/:id") { conn in
            guard let id = conn.params["id"].flatMap(UUID.init(uuidString:)) else {
                throw NexusHTTPError(.notFound, message: "No badge here")
            }

            let history = try await UptimeContext(conn).badgeHistory(of: id, since: .now.addingTimeInterval(-86400))
            return conn
                .data(Data(BadgeView(history: history).render().utf8), contentType: "image/svg+xml")
                .putRespHeader(.cacheControl, "public, max-age=60")
        }
    }
}
