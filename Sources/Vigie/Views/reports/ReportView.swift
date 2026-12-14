import Roost

@ESWTemplate("report.esw")
struct ReportView {
    let report: UptimeReport
    let previous: Month?
    let next: Month?

    var csvPath: String {
        "/reports/\(report.month.slug).csv"
    }

    func downtime(_ line: UptimeReport.Line) -> String {
        line.downtime > 0 ? line.downtime.spoken : "None"
    }

    func longest(_ line: UptimeReport.Line) -> String {
        line.longest > 0 ? line.longest.spoken : "-"
    }

    func uptimeClass(_ line: UptimeReport.Line) -> String {
        line.downtime > 0 ? "num mono down-text" : "num mono"
    }
}
