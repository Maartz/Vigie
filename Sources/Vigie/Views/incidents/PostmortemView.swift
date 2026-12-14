import Roost

@ESWTemplate("postmortem.esw")
struct PostmortemView {
    let postmortem: Postmortem

    var roomPath: String {
        "/incidents/\(postmortem.incident.id)"
    }

    var markdownPath: String {
        "/incidents/\(postmortem.incident.id)/postmortem.md"
    }
}
