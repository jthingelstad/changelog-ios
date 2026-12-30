import SwiftUI

extension View {
  /// `refreshable`, lasting at least a second. On iPhone Duo, a refresh that
  /// ended before the pull had settled, with the tab changed right after,
  /// left its spinner above the list for good.
  func pullToRefresh(_ action: @escaping @MainActor () async -> Void) -> some View {
    refreshable {
      let settled = ContinuousClock.now + .seconds(1)
      await action()
      try? await Task.sleep(until: settled)
    }
  }
}
