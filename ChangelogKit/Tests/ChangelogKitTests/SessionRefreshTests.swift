import Foundation
import Testing
@testable import ChangelogKit

@MainActor @Suite struct SessionRefreshTests {
  @Test func tagsFromBeforeSignOutCannotReplaceTheNextAccountsTags() async throws {
    let state = SessionRefresh()
    let first = stubbedClient("refresh-first.test")
    let second = stubbedClient("refresh-second.test")
    for (client, account) in [(first, "first"), (second, "second")] {
      let host = try #require(client.baseURL.host())
      StubProtocol.set(host + "/v1/me", .init(status: 200, body: """
        {"today":"2026-10-29","version":"1","tz":"UTC","send_time":"06:30","wrote_today":false,
         "streak":0,"status":"active","show_badges":false,"days":[],"token":{"name":"test","scopes":["notes:write"]},
         "api_version":"1.4.0","account":"\(account)"}
        """))
      StubProtocol.set(host + "/v1/tags", .init(status: 200, body: """
        {"pinned":["\(account)"],"recent":[]}
        """))
    }
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let old = Task {
      try await state.refresh(using: first, includingTags: true) { _ in
        started.continuation.finish()
        for await _ in release.stream {}
      }
    }
    for await _ in started.stream {}
    state.reset()
    #expect(try await state.refresh(using: second, includingTags: true) { _ in })
    release.continuation.finish()
    #expect(try await old.value == false)
    #expect(state.tags?.pinned == ["second"])
  }

  @Test(arguments: [false, true])
  func anUpcomingResponseAfterSignOutCannotReachTheScreenOrWidget(refused: Bool) async throws {
    let state = SessionRefresh()
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let previous = UpcomingList(today: "2026-10-29", entries: [UpcomingTests.entry])
    let old = Task {
      try await state.upcoming { () async throws(APIError) -> UpcomingList in
        started.continuation.finish()
        for await _ in release.stream {}
        if refused { throw .notSignedIn }
        return previous
      }
    }
    for await _ in started.stream {}
    state.reset()
    let empty = UpcomingList(today: "2026-10-30", entries: [])
    _ = try await state.upcoming { empty }
    release.continuation.finish()
    do {
      _ = try await old.value
      Issue.record("Upcoming returned a previous session's dates")
    } catch let error as APIError {
      #expect(!error.signedOut)
    }
    #expect(state.soon == [])
  }
}
