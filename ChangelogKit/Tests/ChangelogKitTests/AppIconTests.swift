import Testing
@testable import ChangelogKit

@Suite struct AppIconTests {
  @Test func thePickerOffersAllFiveInOrder() {
    #expect(AppIcon.allCases == [.versions, .paper, .copper, .terminal, .afterglow])
  }

  @Test func namesMatchTheAssetCatalog() {
    #expect(AppIcon.named(nil) == .versions)
    #expect(AppIcon.named("AppIcon-Terminal") == .terminal)
    #expect(AppIcon.named("Gone") == .versions)
    #expect(AppIcon.versions.alternateName == nil)
    #expect(AppIcon.afterglow.alternateName == "AppIcon-Afterglow")
    #expect(AppIcon.paper.preview == "AppIcon-Paper-Preview")
  }
}
