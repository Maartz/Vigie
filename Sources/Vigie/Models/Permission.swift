enum Permission: Sendable, CaseIterable {
    case manageMembers
    case manageMonitors
    case receiveAlerts
    case actOnIncident
    case viewAudit
    case manageOnCall
}

extension Membership.Role {
    func can(_ permission: Permission) -> Bool {
        switch permission {
        case .manageMembers: self == .admin
        case .manageMonitors: self == .admin || self == .responder
        case .receiveAlerts: self == .responder
        // The escalation alerts the admins: they take the incident, or hand it on.
        case .actOnIncident: self == .admin || self == .responder
        case .viewAudit: self == .admin || self == .observer
        case .manageOnCall: self == .admin
        }
    }
}
