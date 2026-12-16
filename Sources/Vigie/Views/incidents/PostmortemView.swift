import Roost

@ESWTemplate("postmortem.esw")
struct PostmortemView {
    let postmortem: Postmortem
    /// An admin or a responder: they write the impact and the follow-ups.
    var canWrite = false
    /// Who can own a follow-up.
    var owners: [Person] = []
    /// The impact's form after a refusal; nil shows the saved text.
    var impactForm: FormValues? = nil
    var followUpForm = FormValues([:])

    var roomPath: String {
        "/incidents/\(postmortem.incident.id)"
    }

    var markdownPath: String {
        "/incidents/\(postmortem.incident.id)/postmortem.md"
    }

    var impactPath: String {
        "/incidents/\(postmortem.incident.id)/impact"
    }

    var followUpsPath: String {
        "/incidents/\(postmortem.incident.id)/follow-ups"
    }

    func togglePath(_ line: IncidentsContext.FollowUpLine) -> String {
        "\(followUpsPath)/\(line.followUp.id)"
    }

    var impactValues: FormValues {
        impactForm ?? FormValues(["impact": postmortem.impact ?? ""])
    }

    /// The form shows open after a refusal, with what was typed.
    var impactOpen: Bool {
        impactForm != nil
    }

    var ownerOptions: [(value: String, label: String)] {
        [(value: "", label: "Nobody yet")] + owners.map { (value: $0.id.uuidString, label: $0.displayName) }
    }

    var openCount: Int {
        postmortem.followUps.count { !$0.followUp.isDone }
    }

    var followUpSummary: String {
        let total = postmortem.followUps.count
        guard total > 0 else { return "Nothing yet" }
        return openCount == 0 ? "All \(total) done" : "\(openCount) of \(total) still to do"
    }

    func doneNote(_ line: IncidentsContext.FollowUpLine) -> String {
        guard let doneAt = line.followUp.doneAt else { return "" }
        return "Done \(UTC.minute(doneAt)) UTC" + (line.doneBy.map { " by \($0.displayName)" } ?? "")
    }

    func itemClass(_ line: IncidentsContext.FollowUpLine) -> String {
        line.followUp.isDone ? "follow-up done" : "follow-up"
    }

    func toggleLabel(_ line: IncidentsContext.FollowUpLine) -> String {
        line.followUp.isDone ? "Mark “\(line.followUp.title)” as not done" : "Mark “\(line.followUp.title)” as done"
    }
}
