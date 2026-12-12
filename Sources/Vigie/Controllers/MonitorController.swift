import Roost

/// The list is the live page at /monitors, so the resource has no index action.
@Resource(except: [.index, .show])
struct MonitorController {}
