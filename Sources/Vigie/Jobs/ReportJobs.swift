import Roost

/// On the 1st of each month, mails each organization's admins last month's uptime report,
/// with its CSV attached. It doesn't retry: a retry would mail again the admins it
/// already reached.
struct MonthlyReportJob: RoostJob {
    struct Parameters: Codable, Sendable {}

    func execute(parameters _: Parameters, context: JobContext) async throws {
        try await Self.send(month: Month(containing: .now).previous, repo: context.repo(), mailer: context.mailer)
    }

    /// Mails `month`'s report to the admins of every organization that had monitors then.
    /// One mail that fails doesn't stop the others; the first failure is thrown at the end.
    static func send(month: Month, now: Date = .now, repo: any Repo, mailer: any MailDelivery) async throws {
        var firstFailure: (any Error)?
        for organization in try await repo.query(Organization.self).orderBy(\.createdAt, .asc).all() {
            do {
                let report = try await Reports.monthly(of: organization, month: month, now: now, in: repo)
                guard !report.lines.isEmpty else { continue }
                let link = try Roost.url("/reports/\(month.slug)")
                let body = (["\(organization.name)'s uptime for \(month.name) (UTC):", ""] + report.summary
                    + ["", "The details are attached as CSV, and on Vigie: \(link)"]).joined(separator: "\n")
                let attachment = EmailAttachment(filename: report.filename, contentType: "text/csv", data: Data(report.csv.utf8))
                for admin in try await OrganizationsContext(repo: repo).adminEmails(of: organization.id) {
                    do {
                        try await mailer.deliver(Email(
                            to: admin, from: "Vigie <reports@vigie.local>",
                            subject: "\(organization.name) uptime report: \(month.name)", body: body, attachments: [attachment]
                        ))
                    } catch {
                        firstFailure = firstFailure ?? error
                    }
                }
            } catch {
                firstFailure = firstFailure ?? error
            }
        }
        if let firstFailure {
            throw firstFailure
        }
    }
}
