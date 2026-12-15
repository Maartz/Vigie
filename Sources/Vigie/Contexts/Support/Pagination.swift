import Roost

/// Where a long list is: its page, counted from 1, how many rows a page holds, and how many
/// there are in all.
struct Pagination: Sendable, Equatable {
    var number = 1
    var size: Int
    var total = 0

    var pages: Int {
        Swift.max(1, (total + size - 1) / size)
    }

    var hasPrevious: Bool {
        number > 1
    }

    var hasNext: Bool {
        number < pages
    }

    /// Such as "26–50 of 120".
    var range: String {
        guard total > 0 else { return "None" }
        return "\((number - 1) * size + 1)–\(Swift.min(number * size, total)) of \(total)"
    }
}

extension Query {
    /// The rows of page `number`, with where they are. Past the last page, a page shows the
    /// last one's rows; an API client wants none instead, to know it has them all, so it
    /// passes `clamped: false`.
    func paginate(_ number: Int, size: Int, clamped: Bool = true) async throws -> (items: [T], pagination: Pagination) {
        let total = try await count()
        var pagination = Pagination(size: size, total: total)
        pagination.number = clamped ? Swift.min(Swift.max(number, 1), pagination.pages) : Swift.max(number, 1)
        let items = try await limit(size).offset((pagination.number - 1) * size).all()
        return (items, pagination)
    }
}
