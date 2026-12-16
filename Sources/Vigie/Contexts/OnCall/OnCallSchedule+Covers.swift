import Foundation

extension OnCallSchedule {
    /// Who is on call at an instant, and until when: the rotation's shift, or a cover.
    struct Now: Sendable, Equatable {
        let user: UUID
        let until: Date
        /// The cover that put `user` on call, or nil for the rotation's own shift.
        let cover: UUID?
    }

    /// Who is on call at `date` once `covers` apply. The latest cover created wins where
    /// covers overlap. Otherwise the shift holds, until it ends or a cover starts.
    func resolve(covers: [OnCallCover], at date: Date) -> Now? {
        let latestFirst = covers.sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
        if let index = latestFirst.firstIndex(where: { $0.startsAt <= date && date < $0.endsAt }) {
            let cover = latestFirst[index]
            // A newer cover starting before this one ends takes over from then.
            let takeover = latestFirst[..<index].map(\.startsAt).filter { $0 > date }.min()
            return Now(user: cover.userId, until: min(cover.endsAt, takeover ?? cover.endsAt), cover: cover.id)
        }
        guard let shift = shift(at: date) else { return nil }
        let nextCover = covers.map(\.startsAt).filter { $0 > date }.min()
        return Now(user: shift.member, until: min(shift.end, nextCover ?? shift.end), cover: nil)
    }
}
