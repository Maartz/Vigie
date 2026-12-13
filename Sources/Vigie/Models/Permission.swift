enum Permission: Sendable, CaseIterable {
    case manageMembers
    case manageMonitors
    case receiveAlerts
    case actOnIncident
    case viewAudit
}

extension Membership.Role {
    func can(_ permission: Permission) -> Bool {
        switch permission {
        case .manageMembers: self == .admin
        case .manageMonitors: self == .admin || self == .responder
        case .receiveAlerts, .actOnIncident: self == .responder
        case .viewAudit: self == .admin || self == .observer
        }
    }
}
