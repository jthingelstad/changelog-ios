import Foundation
import Testing
@testable import ChangelogKit

@Suite struct QuickNoteTests {
  private func place() -> (inbox: ShareInbox, app: Outbox) {
    let root = FileManager.default.temporaryDirectory.appending(path: "changelog quick " + UUID().uuidString, directoryHint: .isDirectory)
    let app = Outbox(file: root.appending(path: "app/outbox.json"), files: root.appending(path: "app/files", directoryHint: .isDirectory))
    return (ShareInbox(folder: root.appending(path: "shares", directoryHint: .isDirectory)), app)
  }

  private func queued(_ inbox: ShareInbox) async throws -> (share: (outbox: Outbox, file: URL), item: OutboxItem) {
    let share = inbox.open()
    let item = try await share.outbox.enqueue(.post(NotePost(text: "Fixed the gate #house", writtenAt: "2026-10-28T07:45:00-05:00")), account: "acct_a")
    return (share, item)
  }

  private func names(_ inbox: ShareInbox) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: inbox.folder.path(percentEncoded: false))) ?? []).filter { $0.hasSuffix(".json") }
  }

  @Test func aReplacementTokenCannotSendAShareFromAnotherAccount() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("acct_a", forKey: AppGroup.accountKey)
    #expect(AccountBinding.draftAccount(for: "original", in: defaults) == "acct_a")
    #expect(AccountBinding.verified(for: "original", in: defaults) == nil)
    AccountBinding.save("acct_a", for: "original", in: defaults)
    #expect(AccountBinding.verified(for: "original", in: defaults) == "acct_a")
    #expect(AccountBinding.verified(for: "replacement", in: defaults) == nil)
    let (inbox, app) = place()
    let (share, _) = try await queued(inbox)
    let other = QuickNote.Delivery(client: stubbedClient("different.test"), account: "acct_b")
    let answer = await QuickNote.send(share, from: inbox, with: other, within: .seconds(1))
    #expect(answer == .waiting && StubProtocol.requests("different.test").isEmpty)
    #expect(await inbox.adopt(into: app) == 1)
    #expect(await app.waiting.first?.account == "acct_a")
  }

  @Test func lockingEndsReadsButKeepsTheSendingSession() {
    var session = ReadSession()
    let started = session
    session.lock()
    #expect(session != started)
    #expect(session.id == started.id)
    #expect(ReadSession().id != session.id)
    for (current, cancelled) in [(session, false), (started, true), (ReadSession(), false)] {
      do {
        try current.check(started, cancelled: cancelled)
        Issue.record("stale read was accepted")
      } catch {
        #expect(!error.signedOut && error.code == "cancelled")
      }
    }
  }

  @Test func sentInTimeLeavesNothingForTheApp() async throws {
    StubProtocol.set("quick-filed.test", .init(status: 201, body: """
      {"note":{"id":"t-3f9c","date":"2026-10-28","version":"4.5.136","revision":"9c1e5b0a2f7d4e3c8b6a1f0e","token":"Changelog"}}
      """))
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox)
    let outcome = await QuickNote.send(share, from: inbox, with: .init(client: stubbedClient("quick-filed.test"), account: "acct_a"), within: .seconds(10))
    #expect(StubProtocol.requests("quick-filed.test").first?.url?.query == "durable=true")
    guard case .filed(let receipt) = outcome else {
      Issue.record("expected filed, got \(outcome)")
      return
    }
    #expect(QuickNote.said(outcome) == "Filed in 4.5.136.")
    #expect(receipt.note.id == "t-3f9c")
    #expect(names(inbox).isEmpty)
    #expect(await inbox.adopt(into: app) == 0)
    let request = try #require(StubProtocol.requests("quick-filed.test").first)
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == item.idempotencyKey)
  }

  @Test func offlineItWaitsForTheAppUnderTheSameKey() async throws {
    // No answer set for this host: the stub fails as if offline.
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox)
    let outcome = await QuickNote.send(share, from: inbox, with: .init(client: stubbedClient("quick-offline.test"), account: "acct_a"), within: .seconds(10))
    #expect(outcome == .waiting)
    #expect(QuickNote.said(outcome) == "Saved. Changelog sends it when it can.")
    #expect(await inbox.adopt(into: app) == 1)
    #expect(await app.waiting.first?.id == item.id)
  }

  @Test func signedOutItIsLeftForTheApp() async throws {
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox)
    let outcome = await QuickNote.send(share, from: inbox, with: nil, within: .seconds(10))
    #expect(outcome == .noToken)
    #expect(QuickNote.said(outcome) == "Saved. Open Changelog to send it.")
    #expect(await inbox.adopt(into: app) == 1)
    #expect(await app.waiting.first?.id == item.id)
  }

  @Test func aRevokedTokenSaysToSignInAgain() async throws {
    StubProtocol.set("quick-revoked.test", .init(status: 401, body: #"{"error":{"code":"unauthorized","message":"That token was revoked."}}"#))
    let (inbox, app) = place()
    let (share, _) = try await queued(inbox)
    let outcome = await QuickNote.send(share, from: inbox, with: .init(client: stubbedClient("quick-revoked.test"), account: "acct_a"), within: .seconds(10))
    #expect(outcome == .signedOut)
    #expect(await inbox.adopt(into: app) == 1)
  }

  /// Filed, in an answer this build can't read: it says so, and leaves
  /// nothing for the app to send again.
  @Test func filedInAnAnswerItCantReadSaysFiled() async throws {
    StubProtocol.set("queue-quick-unread.test", .init(status: 201, body: #"{"receipt":{"shape":"from a newer server"}}"#))
    let (inbox, app) = place()
    let (share, _) = try await queued(inbox)
    let outcome = await QuickNote.send(share, from: inbox, with: .init(client: stubbedClient("queue-quick-unread.test"), account: "acct_a"), within: .seconds(10))
    #expect(outcome == .sent)
    #expect(QuickNote.said(outcome) == "Filed.")
    #expect(names(inbox).isEmpty)
    #expect(await inbox.adopt(into: app) == 0)
  }

  @Test func whatItSaysNeverHasTheWords() {
    let receipt = NoteReceipt(note: NoteRef(id: "t-1", date: "2026-10-28", version: "4.5.136", revision: "r"),
                              unlocked: [Unlocked(key: "api", name: "API release")])
    for outcome: QuickNote.Outcome in [.filed(receipt), .refused("That note is too long."), .signedOut, .waiting, .noToken] {
      #expect(!QuickNote.said(outcome).contains("gate"))
    }
    #expect(QuickNote.said(.filed(receipt)) == "Unlocked: API release")
  }

  /// The sticky tag goes in the tags field by name, so one with a space
  /// stays one tag; the words are sent as written.
  @Test func theStickyTagGoesInTheTagsField() {
    #expect(QuickNote.words("  Fixed the gate\n") == "Fixed the gate")
    #expect(QuickNote.tags(sticky: "house") == ["house"])
    #expect(QuickNote.tags(sticky: "#Road  Trip") == ["Road Trip"])
    #expect(QuickNote.tags(sticky: nil) == nil)
    #expect(QuickNote.tags(sticky: "#") == nil)
    #expect(NotePost(text: "Fixed the gate", writtenAt: "2026-11-08T09:00:00-06:00", tags: QuickNote.tags(sticky: "Road Trip")).request.tags == ["Road Trip"])
    #expect(NotePost(text: "Fixed the gate", writtenAt: "2026-11-08T09:00:00-06:00", tags: QuickNote.tags(sticky: nil)).request.tags == nil)
  }
}
