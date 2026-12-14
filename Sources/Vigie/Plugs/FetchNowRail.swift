import Roost

/// Loads the rail the layout shows above a member's pages, for a page read in the
/// browser: a form's post or the rail's own stream has no layout to show it in.
func fetchNowRail() -> Plug {
    { conn in
        guard conn.request.method == .get, conn.request.path != RailController.streamPath,
              conn.currentOrganizationID != nil,
              let member = try? await Member.current(conn) else { return conn }
        return conn.assign(NowRailKey.self, value: try await NowRail.load(for: member, repo: conn.repo()))
    }
}
