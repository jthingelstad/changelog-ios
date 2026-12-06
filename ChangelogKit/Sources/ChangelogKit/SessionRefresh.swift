import Foundation
import Observation

/// Reads feeding the app's account state and widget. Every response belongs to
/// the session that requested it. A later read of the same resource wins.
@MainActor @Observable
public final class SessionRefresh {
  public var tags: Tags?
  public private(set) var soon: [WidgetSnapshot.Soon]?
  @ObservationIgnored private var session = 0
  @ObservationIgnored private var profiles = 0
  @ObservationIgnored private var tagReads = 0
  @ObservationIgnored private var upcomingReads = 0

  public init(soon: [WidgetSnapshot.Soon]? = nil) { self.soon = soon }

  public func reset(keepingAccountData: Bool = false) {
    session += 1
    guard !keepingAccountData else { return }
    tags = nil
    soon = nil
  }

  public func refresh(using client: APIClient, includingTags: Bool,
                      took: (Me) async -> Void) async throws(APIError) -> Bool {
    let started = session
    profiles += 1
    let profileRead = profiles
    if includingTags { tagReads += 1 }
    let tagRead = tagReads
    async let fetchedTags = includingTags ? try? await client.tags() : nil
    let me: Me
    do { me = try await client.me() } catch {
      guard started == session, profileRead == profiles else { return false }
      throw error
    }
    guard started == session else { return false }
    if profileRead == profiles { await took(me) }
    let answer = await fetchedTags
    guard started == session else { return false }
    if includingTags, tagRead == tagReads { tags = answer }
    if profileRead == profiles {
      if me.token.scopes.contains("upcoming") {
        _ = try? await upcoming(client.upcoming)
      } else {
        upcomingReads += 1
        soon = nil
      }
    }
    return started == session
  }

  /// The Upcoming screen and background refresh share the same widget cache.
  public func upcoming(_ fetch: () async throws(APIError) -> UpcomingList) async throws(APIError) -> UpcomingList {
    let started = session
    upcomingReads += 1
    let read = upcomingReads
    let list: UpcomingList
    do { list = try await fetch() } catch {
      guard started == session else { throw .network(URLError(.cancelled)) }
      throw error
    }
    guard started == session else { throw .network(URLError(.cancelled)) }
    if read == upcomingReads { soon = WidgetSnapshot.soonest(list.entries) }
    return list
  }
}
