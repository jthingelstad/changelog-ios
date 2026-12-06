import Foundation
import Testing
@testable import ChangelogKit

@Suite struct QuickNoteTests {
  private func place() -> (inbox: ShareInbox, app: Outbox) {
    let root = FileManager.default.temporaryDirectory.appending(path: "changelog quick " + UUID().uuidString, directoryHint: .isDirectory)
    let app = Outbox(file: root.appending(path: "app/outbox.json"), files: root.appending(path: "app/files", directoryHint: .isDirectory))
    return (ShareInbox(folder: root.appending(path: "shares", directoryHint: .isDirectory)), app)
  }

  private func queued(_ inbox: ShareInbox, account: String? = "acct_fixture", withFile: Bool = false) async throws -> (share: (outbox: Outbox, file: URL), item: OutboxItem) {
    let share = inbox.open()
    var post = NotePost(text: "Fixed the gate #house", writtenAt: "2026-10-28T07:45:00-05:00")
    if withFile {
      let file = QueuedFile(type: "application/pdf", name: "Gate.pdf", size: 1)
      try share.outbox.keep(Data([7]), as: file)
      post.files = [file]
    }
    let item = try await share.outbox.enqueue(.post(post), account: account)
    return (share, item)
  }

  private func names(_ inbox: ShareInbox) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: inbox.folder.path(percentEncoded: false))) ?? []).filter { $0.hasSuffix(".json") }
  }

  @Test func sentInTimeLeavesNothingForTheApp() async throws {
    StubProtocol.set("quick-filed.test", .init(status: 201, body: """
      {"note":{"id":"t-3f9c","date":"2026-10-28","version":"4.5.136","revision":"9c1e5b0a2f7d4e3c8b6a1f0e","token":"Changelog"}}
      """))
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox)
    let client = stubbedClient("quick-filed.test")
    let outcome = await QuickNote.send(share, from: inbox, with: client, within: .seconds(10),
                                       accountProof: QuickNote.accountProof(for: item.account, client: client))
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
    let client = stubbedClient("quick-offline.test")
    let outcome = await QuickNote.send(share, from: inbox, with: client, within: .seconds(10),
                                       accountProof: QuickNote.accountProof(for: item.account, client: client))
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
    let (share, item) = try await queued(inbox)
    let client = stubbedClient("quick-revoked.test")
    let outcome = await QuickNote.send(share, from: inbox, with: client, within: .seconds(10),
                                       accountProof: QuickNote.accountProof(for: item.account, client: client))
    #expect(outcome == .signedOut)
    #expect(await inbox.adopt(into: app) == 1)
  }

  /// Filed, in an answer this build can't read: it says so, and leaves
  /// nothing for the app to send again.
  @Test func filedInAnAnswerItCantReadSaysFiled() async throws {
    StubProtocol.set("queue-quick-unread.test", .init(status: 201, body: #"{"receipt":{"shape":"from a newer server"}}"#))
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox)
    let client = stubbedClient("queue-quick-unread.test")
    let outcome = await QuickNote.send(share, from: inbox, with: client, within: .seconds(10),
                                       accountProof: QuickNote.accountProof(for: item.account, client: client))
    #expect(outcome == .sent)
    #expect(QuickNote.said(outcome) == "Filed.")
    #expect(names(inbox).isEmpty)
    #expect(await inbox.adopt(into: app) == 0)
  }

  @Test(arguments: ["acct_first", nil] as [String?])
  func anAccountSwitchHoldsTheShareBeforeUploadingOrSending(stamp: String?) async throws {
    let host = stamp == nil ? "quick-unknown.test" : "quick-switched.test"
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox, account: stamp, withFile: true)
    let client = stubbedClient(host)
    var previous = client
    previous.token = "previous-fixture"
    let oldProof = QuickNote.accountProof(for: stamp, client: previous)
    StubProtocol.set(host, .init(status: 200, body: """
      {"today":"2026-10-29","version":"1","tz":"UTC","send_time":"06:30","wrote_today":false,
       "streak":0,"status":"active","show_badges":false,"days":[],"token":{"name":"test","scopes":["notes:write"]},
       "api_version":"1.4.0","account":"acct_second"}
      """))
    let outcome = await QuickNote.send(share, from: inbox, with: client, within: .seconds(5), accountProof: oldProof)
    #expect(outcome == .waiting)
    #expect(StubProtocol.requests(host).map { $0.url?.path } == ["/v1/me"])
    #expect(await inbox.adopt(into: app) == 1)
    #expect(await app.waiting == [item])
    let file = try #require(item.files.first)
    #expect(try Data(contentsOf: #require(app.url(for: file))) == Data([7]))
  }

  @Test(arguments: ["1.3.0", "1.4.0"])
  func aShareFromBeforeAccountBindingsVerifiesItsClient(version: String) async throws {
    let host = "quick-upgrade-\(version).test"
    let (inbox, app) = place()
    let (share, item) = try await queued(inbox, account: nil)
    StubProtocol.set(host + "/v1/me", .init(status: 200, body: """
      {"today":"2026-10-29","version":"1","tz":"UTC","send_time":"06:30","wrote_today":false,
       "streak":0,"status":"active","show_badges":false,"days":[],"token":{"name":"test","scopes":["notes:write"]},
       "api_version":"\(version)"}
      """))
    StubProtocol.set(host + "/v1/notes", .init(status: 201, body: """
      {"note":{"id":"n","date":"2026-10-29","version":"1","revision":"r"}}
      """))
    let outcome = await QuickNote.send(share, from: inbox, with: stubbedClient(host), within: .seconds(5), accountProof: nil)
    let paths = StubProtocol.requests(host).map { $0.url?.path }
    if version == "1.3.0" {
      guard case .filed = outcome else { Issue.record("the legacy share wasn't filed"); return }
      #expect(paths == ["/v1/me", "/v1/notes"])
    } else {
      #expect(outcome == .waiting)
      #expect(paths == ["/v1/me"])
      #expect(await inbox.adopt(into: app) == 1)
      #expect(await app.waiting == [item])
    }
  }

  @Test func theAccountMirrorOnlyVerifiesTheSessionThatIdentifiedIt() throws {
    let suite = "changelog.quick-note." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = stubbedClient("quick-mirror.test")
    var me = NotificationPlanTests.me()
    me.apiVersion = "1.4.0"
    me.account = "acct_first"
    QuickNote.rememberAccount(me, for: client, in: defaults)
    let proof = try #require(defaults.data(forKey: QuickNote.accountProofKey))
    #expect(defaults.string(forKey: AppGroup.accountKey) == me.account)
    #expect(proof == QuickNote.accountProof(for: me.account, client: client))
    var other = client
    other.token = "another-fixture"
    #expect(proof != QuickNote.accountProof(for: me.account, client: other))
    #expect(proof != QuickNote.accountProof(for: "acct_second", client: client))
    me.account = nil
    QuickNote.rememberAccount(me, for: client, in: defaults)
    #expect(defaults.data(forKey: QuickNote.accountProofKey) == nil)
    #expect(me.outboxRecipient == nil)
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
