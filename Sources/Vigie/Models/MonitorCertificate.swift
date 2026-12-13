import Roost

@Schema("monitor_certificates")
struct MonitorCertificate {
    @ID var id: Int
    @ForeignKey var monitorId: UUID
    @Column var expiresAt: Date?
    @Column var checkedAt: Date
    @Column var warnedAt: Date?
}
