/// The app's icons, from the 2026-11-01 icon study (scripts/make_icons.sh,
/// which names the sets in the app's asset catalog by these raw values):
/// Versions, and four editions. Everyone chooses among all five (Jamie,
/// 2026-12-29); until then the four were for Supporting Members of the Weekly
/// Thing, which App Review guideline 3.1.1 doesn't allow.
public enum AppIcon: String, CaseIterable, Identifiable, Sendable {
  case versions = "AppIcon"
  case paper = "AppIcon-Paper"
  case copper = "AppIcon-Copper"
  case terminal = "AppIcon-Terminal"
  case afterglow = "AppIcon-Afterglow"

  public var id: String { rawValue }
  /// What `setAlternateIconName` takes: nil is the primary icon.
  public var alternateName: String? { self == .versions ? nil : rawValue }
  /// The small copy Settings shows (an imageset beside each icon set), since
  /// an icon set can't be drawn as an image.
  public var preview: String { rawValue + "-Preview" }
  public var title: String {
    switch self {
    case .versions: "Versions"
    case .paper: "Paper"
    case .copper: "Copper"
    case .terminal: "Terminal"
    case .afterglow: "Afterglow"
    }
  }

  public static func named(_ name: String?) -> AppIcon {
    name.flatMap(AppIcon.init(rawValue:)) ?? .versions
  }
}
