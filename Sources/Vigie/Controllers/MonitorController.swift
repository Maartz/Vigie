import Roost

/// The list is the live page at /monitors, so the resource has no index action. A
/// monitor is archived from the live pages, never deleted.
@Resource(except: [.index, .show, .delete])
struct MonitorController {}
