import ChangelogKit
import CoreGraphics
import Foundation
import Network
import Observation
import UIKit
import WidgetKit

/// The app's one source of truth: who it's signed in as, today's version, the
/// tag row, what's waiting to go and what happened today. Everything a note
/// says stays on this phone or goes to Release Notes; nothing is logged.
@MainActor @Observable
final class AppModel {
  enum Phase: Equatable { case starting, signedOut, signedIn }

  private(set) var phase: Phase = .starting
  private(set) var me: Me?
  private(set) var tags: Tags?
  private(set) var today: [ActivityItem] = []
  /// The words of today's notes this token wrote, by note id, read back on
  /// each refresh (`TodayWords`). In memory only.
  private var todayWords: [String: String] = [:]
  /// Today's notes, whole and from anywhere, for a token that may read them
  /// (Jamie, 2026-11-05), oldest first. Only this token's while reading is
  /// locked. In memory only: never on disk, in the App Group, a widget, a
  /// notification or what Siri says.
  private(set) var todayNotes: [NoteDetail] = []
  /// `todayNotes` has been read, so an empty list means an empty day.
  private(set) var todayNotesRead = false
  /// Moves on each time a change this phone made reaches Release Notes, so
  /// what a screen has read it reads again.
  private(set) var changes = 0
  /// The same for check-ins, which Activity lists.
  private(set) var checkInChanges = 0
  /// Check in now is finding the phone.
  private(set) var checkingIn = false
  /// Reading asks for Face ID when the owner comes back to the app. Off until
  /// turned on, and never in the way of capture: Log, Share and Siri write
  /// whether it is locked or not.
  private(set) var lockOn: Bool
  /// The old token outlived the switch. Said on Notes itself, because the
  /// button that asked has gone by the time this is known.
  var readingNotice: String?
  /// Face ID said yes since the app last left the screen.
  private var unlocked = false
  /// Each read of Today, so one that finishes after a newer read (or after
  /// signing out) changes nothing.
  private var todayGeneration = 0
  private(set) var waiting: [OutboxItem] = []
  /// The account the token signed in now opens (`/v1/me`'s `account`, API
  /// 1.4.0), kept on this phone so a launch offline knows it, and mirrored
  /// into the App Group for shares and Siri. Every write is stamped with it,
  /// and a note written under another account is held (`isHeld`).
  private(set) var account: String?
  /// The token an earlier build left signed in, whose queued notes carry no
  /// account: they were written under it, and its first read of `/v1/me`
  /// here stamps them with its account (`took`).
  @ObservationIgnored private var unstamped: String?
  @ObservationIgnored private var accountsBegun = false
  private(set) var lastFiled: NoteReceipt?
  private(set) var toast: String?
  private(set) var problem: String?
  /// Upcoming reminders as notifications on this phone, off until turned on.
  private(set) var remindersOn: Bool
  private(set) var remindersProblem: String?
  /// Moves on when reminders are turned on or off or the session ends, so
  /// an update still waiting on the server can't schedule them again.
  private var remindersGeneration = 0
  /// The rebuild of the reminders under way, one at a time; asked for again
  /// meanwhile, it runs once more when it ends.
  @ObservationIgnored private var remindersRun: Task<Void, Never>?
  @ObservationIgnored private var remindersAgain = false
  /// When the queue next wants a try, for the background refresh: after a
  /// run that left notes waiting (offline, a day's limit, Release Notes
  /// busy). Nil when nothing waits to go.
  @ObservationIgnored private var queueAfter: Date?
  /// The daily prompt, off by default.
  private(set) var promptOn: Bool
  private(set) var promptProblem: String?
  /// The activity this phone tells of, each kind chosen in Settings; none
  /// until then.
  private(set) var activityNotices: Set<ActivityNoticeKind>
  private(set) var activityProblem: String?
  /// The draft, with its files and place below, is kept on this phone as
  /// it changes (`DraftStore`), so a relaunch finds it.
  var draft = "" {
    didSet { if draft != oldValue { keepDraftSoon() } }
  }
  /// The tags added in the box's tags field, by name (API 1.21.0). Its
  /// #words are tags too, after these.
  private(set) var draftTags: [Tag] = [] {
    didSet { if draftTags != oldValue { keepDraftSoon() } }
  }
  /// Files on the draft, their bytes already beside the queue.
  private(set) var draftFiles: [QueuedFile] = [] {
    didSet { keepDraftSoon() }
  }
  /// Small pictures of the draft's photos, for the composer only.
  private(set) var thumbnails: [UUID: CGImage] = [:]

  /// Where the draft was written: the phone's spot, and the place Release
  /// Notes named for it (nil offline, named when the note is sent).
  private(set) var spot: Spot? {
    didSet { keepDraftSoon() }
  }
  private(set) var here: Here? {
    didSet { keepDraftSoon() }
  }
  /// A business nearby the owner picked, if any.
  private(set) var venue: String? {
    didSet { keepDraftSoon() }
  }
  /// Heres under way: the phone being found and named, or a moment's place
  /// being named.
  private var finding = 0
  var locating: Bool { finding > 0 }
  /// Moves on each time a place is asked for, so a fix of the phone that
  /// comes after a moment's place was picked doesn't replace it.
  private var placeAsk = 0
  /// The place was the last note's, and no draft has begun with it yet.
  private var spotLeft = false
  /// Moves on when a sign-out drops the draft, so a file still being read
  /// for the old draft is removed, never added to the next one.
  @ObservationIgnored private var draftGeneration = 0
  private var spotAt: Date?
  /// The owner left the place off this draft.
  private var placeOff = false {
    didSet { keepDraftSoon() }
  }
  /// The place is a moment's, not where the phone is: "Add where I am"
  /// never moves it, and it goes with this note alone.
  private var placeFromMoment = false {
    didSet { keepDraftSoon() }
  }
  /// The day a moment files the draft to; nil for today.
  private(set) var day: String? {
    didSet { keepDraftSoon() }
  }
  /// What the last moment picked left out (a video), for the person, never
  /// the note.
  private(set) var momentNotice: String?
  /// A moment going into the draft: its photos copied, its place named.
  private(set) var addingMoment = false
  /// The versions of days besides today and those ahead that the app has
  /// seen, from activity rows and receipts, in memory only. Never worked
  /// out here.
  private var versions: [String: String] = [:]
  /// The spot a Here under way is naming, and the notes committed meanwhile,
  /// which that Here names when it answers rather than a second lookup.
  private var naming: Spot?
  private var waitingOnName: [UUID] = []

  /// "Add where I am": every note gets a place without asking. Kept on
  /// this phone; each Here is a lookup Release Notes pays for.
  var hereByDefault: Bool {
    didSet { defaults.set(hereByDefault, forKey: "here") }
  }

  /// A tag, by name, that rides on every note until turned off (a trip, a
  /// project), in its tags field, so "Road Trip" stays one tag. Kept on this
  /// phone only: a habit of the moment, not a setting. One kept before tags
  /// had names is its key, which reads as a name.
  var sticky: String? {
    didSet {
      defaults.set(sticky, forKey: "sticky")
      AppGroup.defaults?.set(sticky, forKey: "sticky")
    }
  }

  /// The share extension reads the server and the sticky tag from the App
  /// Group, so a shared note goes where the app's do, tagged as they are.
  var server: URL {
    didSet {
      defaults.set(server.absoluteString, forKey: "server")
      AppGroup.defaults?.set(server.absoluteString, forKey: "server")
    }
  }

  private let tokens: TokenStore
  private let outbox: Outbox
  private let drafts: DraftStore
  private let defaults: UserDefaults
  private(set) var readSession = ReadSession()
  private var token: String? {
    didSet {
      readSession = ReadSession()
      todayGeneration += 1
    }
  }
  /// Nothing is kept until the draft kept before is back, so a launch (a
  /// background refresh among them) can't write an empty box over it.
  @ObservationIgnored private var draftRestored = false
  /// Commits putting the draft in the queue: until it is there, the draft
  /// kept stays as it was.
  @ObservationIgnored private var committing = 0
  @ObservationIgnored private var keeping: Task<Void, Never>?

  init(tokens: TokenStore = KeychainTokenStore(accessGroup: AppGroup.id), defaults: UserDefaults = .standard,
       outboxFile: URL? = AppModel.outboxFile) {
    self.tokens = tokens
    self.defaults = defaults
    self.outbox = Outbox(file: outboxFile)
    self.drafts = DraftStore(file: outboxFile?.deletingLastPathComponent().appending(path: "draft.json"))
    self.sticky = defaults.string(forKey: "sticky")
    self.remindersOn = defaults.bool(forKey: "reminders")
    self.promptOn = defaults.bool(forKey: "prompt")
    self.activityNotices = Set((defaults.stringArray(forKey: "activity.notices") ?? []).compactMap(ActivityNoticeKind.init(rawValue:)))
    self.hereByDefault = defaults.bool(forKey: "here")
    self.lockOn = defaults.bool(forKey: "reading.lock")
    #if DEBUG
    self.server = defaults.string(forKey: "server").flatMap(URL.init(string:)) ?? APIClient.production
    #else
    // A release build talks to Release Notes alone, whatever a debug build
    // on this phone left saved.
    self.server = APIClient.production
    #endif
    AppGroup.defaults?.set(server.absoluteString, forKey: "server")
    AppGroup.defaults?.set(sticky, forKey: "sticky")
  }

  static var outboxFile: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appending(path: "outbox.json")
  }

  static var userAgent: String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    return "Changelog/\(version) (iOS \(UIDevice.current.systemVersion))"
  }

  private var client: APIClient? {
    guard let token else { return nil }
    var client = APIClient(baseURL: server, token: token, userAgent: Self.userAgent)
    client.signInID = readSession.id
    return client
  }

  var version: String? { me?.version }
  var tagRow: [Tag] { TagRow.tags(tags) }
  /// The draft's tags as chips: its field's, then its #words.
  var draftChips: [Tag] { Hashtags.chips(draft, field: draftTags) }
  /// The sticky tag as a tag; nil for none.
  var stickyTag: Tag? { sticky.flatMap { try? Hashtags.spelling($0).get() } }

  // MARK: Signing in and out

  func start() async {
    // A token an earlier build kept where only the app could read it moves
    // to the App Group, for the share extension.
    (tokens as? KeychainTokenStore)?.share()
    token = tokens.read()
    PreviewFiles.sweep()
    beginAccounts()
    // The draft a run that ended left (iOS ends an app it isn't showing),
    // and shares the extension couldn't send, come in first, so the sweep
    // after keeps their files.
    await restoreDraft()
    await adoptShares()
    // Files nothing holds, left by a run that ended; the queue's own stay.
    await outbox.sweep(keeping: Set(draftFiles.map(\.id)))
    #if DEBUG
    // `simctl launch` with SIMCTL_CHILD_CHANGELOG_DEV_TOKEN (or a UI test)
    // signs a debug build in to the dev server's fictional account
    // (AGENTS.md, Building). It always wins over a token kept from before,
    // so a run meant for the dev server never writes anywhere else.
    // CHANGELOG_DEV_URL picks another port, on this Mac only.
    let environment = ProcessInfo.processInfo.environment
    if let dev = environment["CHANGELOG_DEV_TOKEN"] {
      let other = environment["CHANGELOG_DEV_URL"].flatMap(URL.init(string:))
      server = other.flatMap { ["localhost", "127.0.0.1"].contains($0.host() ?? "") ? $0 : nil } ?? APIClient.devServer
      token = nil
      account = nil
      problem = await signIn(with: dev)
      if problem == nil { return }
    }
    #endif
    phase = token == nil ? .signedOut : .signedIn
    if phase == .signedIn { await refresh() } else { await endReminders() }
  }

  /// Signed out in the background, the app may have been suspended before
  /// the phone's reminders were cleared: a launch signed out clears them.
  /// Not while the phone is locked, when a token there can't be read either.
  private func endReminders() async {
    guard token == nil, UIApplication.shared.isProtectedDataAvailable else { return }
    await updateReminders()
  }

  /// Checks a pasted token with `/v1/me` before keeping it.
  func signIn(with raw: String) async -> String? {
    guard let candidate = TokenFormat.extract(raw) else {
      return "That isn't a Release Notes token. It starts with rn_."
    }
    return await keep(candidate)
  }

  /// Signs in on Release Notes' own page, which `authenticate` shows (the
  /// sign-in sheet) and answers the app's callback from, or nil when the
  /// sheet was closed. The owner names the token there and chooses what it
  /// may do; it comes back kept as a pasted one is. Nil when signed in, or
  /// when the owner chose Cancel; else what went wrong.
  func signInWithReleaseNotes(through authenticate: (URL) async throws -> URL?) async -> String? {
    let grant: SignIn.Grant
    switch await askForToken(through: authenticate) {
    case .cancelled: return nil
    case .problem(let said): return said
    case .granted(let answer): grant = answer
    }
    let made = APIClient(baseURL: server, token: grant.accessToken, userAgent: Self.userAgent)
    guard let problem = await keep(grant.accessToken) else {
      // Kept without a word, yet not the token in use: the session changed
      // while it was being checked (signed out, or another sign-in won). It
      // is ended like any other this sign-in made and the app didn't keep.
      if token != grant.accessToken { try? await made.revokeToken() }
      return nil
    }
    // A token this sign-in made that the app can't keep is ended, not left
    // behind in the owner's list.
    try? await made.revokeToken()
    return grant.scope.split(separator: " ").contains("notes:write")
      ? problem : "Changelog needs “Add notes” to send notes. Sign in again with it ticked."
  }

  private enum Asked {
    case granted(SignIn.Grant)
    case cancelled
    case problem(String)
  }

  /// Release Notes' own page, for a token. The owner chooses what it may do.
  private func askForToken(through authenticate: (URL) async throws -> URL?) async -> Asked {
    let flow = SignIn(server: server, userAgent: Self.userAgent)
    let clientID: String
    do throws(SignInError) { clientID = try await flow.register() } catch { return .problem(error.message) }
    let callback: URL?
    do { callback = try await authenticate(flow.authorizeURL(clientID: clientID)) } catch {
      return .problem("The sign-in page couldn't open. Try again, or use a token.")
    }
    guard let callback else { return .cancelled }
    do throws(SignInError) {
      guard let code = try flow.code(from: callback) else { return .cancelled }
      return .granted(try await flow.exchange(code: code, clientID: clientID))
    } catch { return .problem(error.message) }
  }

  /// Trades this phone's token for one that may read, on Release Notes' own
  /// page, without signing out: the reminder switches, the queue and what's
  /// on Log all stay (Jamie, 2026-11-05). The old token ends only once the
  /// new one is proved, kept and in use. Nil when it worked or was cancelled,
  /// with `readingNotice` set if the old one couldn't be ended; else what to
  /// say, with nothing changed.
  func allowReading(through authenticate: (URL) async throws -> URL?) async -> String? {
    guard let current = token else { return nil }
    let candidate: String
    #if DEBUG
    // The test cycle can't sign in on the page, so it hands the app a token
    // it made on the dev server, and everything after the page runs as ever.
    let handed = ProcessInfo.processInfo.environment["CHANGELOG_SWITCH_TOKEN"]
    #else
    let handed: String? = nil
    #endif
    if let handed {
      candidate = handed
    } else {
      switch await askForToken(through: authenticate) {
      case .cancelled: return nil
      case .problem(let said): return said
      case .granted(let grant): candidate = grant.accessToken
      }
    }
    let server = self.server, agent = Self.userAgent
    @Sendable func api(_ token: String) -> APIClient { APIClient(baseURL: server, token: token, userAgent: agent) }
    // Signed out while the page was up: the token it made goes unused.
    guard token == current else {
      try? await api(candidate).revokeToken()
      return nil
    }
    let answer = await TokenSwitch.adopt(
      candidate, replacing: current, account: account, store: tokens,
      stillCurrent: { self.token == current },
      me: { (token) async throws(APIError) -> Me in try await api(token).me() },
      revoke: { token in try? await api(token).revokeToken() })
    switch answer {
    case .failure(let refused):
      // Signed out meanwhile: the page that asked isn't there to say it.
      return token == current ? refused.message : nil
    case .success(let fresh):
      // In use before the old one ends, so a send under way sees a token
      // this phone no longer holds and leaves its note for the new one.
      token = candidate
      todayWords = [:]
      if let client { await took(fresh, from: client) }
      var ended = true
      do throws(APIError) { try await api(current).revokeToken() } catch { ended = error.signedOut }
      if !ended, token == candidate { readingNotice = Self.oldNotEnded }
      await refresh()
      return nil
    }
  }

  static let oldNotEnded = "Notes is open, but Release Notes couldn't be reached to end this phone's old token. End it on the web, under Settings, API tokens."

  private func keep(_ candidate: String) async -> String? {
    let started = readSession.id
    let probe = APIClient(baseURL: server, token: candidate, userAgent: Self.userAgent)
    do {
      let me = try await probe.me()
      guard readSession.id == started else { return nil }
      guard me.token.scopes.contains("notes:write") else {
        return "This token can't add notes. Make one with “Add notes” ticked."
      }
      try tokens.write(candidate)
      token = candidate
      guard let client else { return nil }
      await took(me, from: client)
      guard holds(client) else { return nil }
      phase = .signedIn
      await refresh()
      return nil
    } catch let error as APIError {
      return error.message
    } catch {
      return "The token couldn't be kept on this phone."
    }
  }

  /// Revokes the token on the server, then forgets it. Notes still waiting
  /// stay on the phone for the next sign-in; the draft and the sticky tag
  /// don't. When Release Notes can't be
  /// reached to end the token, the sign-in screen says to end it on the web.
  func signOut() async {
    var ended = true
    if let client {
      do throws(APIError) { try await client.revokeToken() } catch { ended = error.signedOut }
      // Signed out meanwhile by an answer that said the token is over: the
      // owner still chose to leave, so the draft goes. Signed in again
      // meanwhile: that session's draft is not this sign-out's to take.
      guard holds(client) else {
        if token == nil { dropDraft() }
        return
      }
    }
    forget()
    dropDraft()
    if !ended { problem = Self.notEnded }
  }

  /// Signing out is the owner leaving this phone: what was being typed, its
  /// files and place, and the sticky tag go too, so whoever signs in next
  /// starts clean (Jamie, 2026-12-24). Only a chosen sign-out does this. A
  /// token that stopped working keeps both, for the owner signing in again.
  private func dropDraft() {
    // A photo, memo or moment still being read, or the phone still being
    // found, belongs to the draft that is going: none lands in the next.
    draftGeneration += 1
    placeAsk += 1
    let files = draftFiles
    draft = ""
    draftFiles = []
    draftTags = []
    thumbnails = [:]
    day = nil
    momentNotice = nil
    clearPlace(off: false)
    sticky = nil
    keepDraft()
    outbox.removeFiles(files)
  }

  static let notEnded = "Changelog signed out, but Release Notes couldn't be reached to end its token. End it on the web, under Settings, API tokens."

  private func forget() {
    if let account { defaults.set(account, forKey: Self.draftOwnerKey) }
    AccountBinding.invalidate(in: AppGroup.defaults)
    AccountBinding.invalidate(in: defaults)
    tokens.clear()
    token = nil
    me = nil
    // Notes still waiting keep their account: signing in to it again sends
    // them, and signing in to another holds them. The account stays in the
    // App Group too, for a share made while signed out.
    account = nil
    if unstamped != nil { endStamping() }
    tags = nil
    today = []
    todayWords = [:]
    todayNotes = []
    todayNotesRead = false
    readingNotice = nil
    unlocked = false
    PreviewFiles.sweep()
    CheckInRecorder.shared.forget()
    versions = [:]
    todayGeneration += 1
    changes += 1
    phase = .signedOut
    // The next sign-in asks again before any reminder comes.
    remindersOn = false
    remindersGeneration += 1
    defaults.set(false, forKey: "reminders")
    promptOn = false
    defaults.set(false, forKey: "prompt")
    activityNotices = []
    defaults.removeObject(forKey: "activity.notices")
    defaults.removeObject(forKey: Self.activityCursor)
    soon = nil
    WidgetSnapshot.clear()
    WidgetCenter.shared.reloadAllTimelines()
    PhoneReminders.clearShown()
    // After any rebuild under way, so none schedules them again.
    Task { await updateReminders() }
  }

  // MARK: Reading

  func refresh() async {
    guard let client else { return }
    do {
      async let me = client.me()
      async let tags = client.tags()
      let fresh = try await me
      await took(fresh, from: client)
      let received = try? await tags
      guard holds(client) else { return }
      // One that failed leaves the tags read before.
      if let received { self.tags = received }
      problem = nil
      guard holds(client) else { return }
      await readSoon()
      guard holds(client) else { return }
      updateWidgets()
      await loadToday()
      await send()
      await updateReminders()
    } catch let error as APIError {
      handle(error, from: client)
      // Unreachable: a refresh later sends what waits, should the
      // connection not come back while the app is open.
      if holds(client) { retryLater(error) }
      // A day's reads used up by reading doesn't hold up the notes: writes
      // have limits of their own.
      if holds(client), error.status == 429 { await send() }
    } catch {}
  }

  private func loadToday() async {
    guard let client, let me else { return }
    todayGeneration += 1
    let generation = todayGeneration
    if me.token.scopes.contains("activity") {
      guard let page = try? await client.activity(limit: 100), generation == todayGeneration else { return }
      // A note's row has its day's version. Another kind's can pair a note's
      // day with the version it happened in (a badge earned today for a note
      // two days back), so only these name a day's version.
      for item in page.items where item.kind == "note.added" {
        if let day = item.day, let version = item.version { versions[day] = version }
      }
      today = page.items.filter { $0.day == me.today || ($0.day == nil && $0.at.hasPrefix(me.today)) }
    }
    if me.token.readsAll {
      guard let notes = await readDay(me.today, mine: !readingOpen, using: client), generation == todayGeneration else { return }
      todayNotes = notes
      todayNotesRead = true
    } else {
      let mine = TodayWords.notes(in: today, by: me.token)
      let words = await TodayWords.read(mine, keeping: todayWords) { note in
        try await client.note(date: note.date, id: note.id).text
      }
      if generation == todayGeneration { todayWords = words }
    }
  }

  /// A whole day's notes, oldest first; nil when a read fails, so what was
  /// read before stays. A day past this many pages is a day of import.
  private func readDay(_ date: String, mine: Bool, using client: APIClient, pages: Int = 5) async -> [NoteDetail]? {
    var notes: [NoteDetail] = []
    var after: String?
    for _ in 0..<pages {
      do throws(APIError) {
        let page = try await client.notes(from: date, to: date, after: after, mine: mine, urls: true)
        notes += page.items
        after = page.next
      } catch {
        if error.signedOut { handle(error, from: client) }
        return nil
      }
      if after == nil { break }
    }
    return notes
  }

  // MARK: Reminders and the daily prompt

  var canRemind: Bool { me?.token.scopes.contains("upcoming") == true }

  /// The Settings toggle. Turning it on asks iOS first; if notifications are
  /// off for Changelog it stays off and says where to allow them.
  func setReminders(_ on: Bool) async {
    remindersGeneration += 1
    remindersProblem = nil
    if on, !(await PhoneReminders.ask()) {
      remindersProblem = Self.notificationsOff
      return await updateReminders()
    }
    remindersOn = on
    defaults.set(on, forKey: "reminders")
    await updateReminders()
  }

  /// The daily prompt's toggle, asking iOS first as reminders do.
  func setPrompt(_ on: Bool) async {
    remindersGeneration += 1
    promptProblem = nil
    if on, !(await PhoneReminders.ask()) {
      promptProblem = Self.notificationsOff
      return await updateReminders()
    }
    promptOn = on
    defaults.set(on, forKey: "prompt")
    await updateReminders()
  }

  static let notificationsOff = "Notifications are off for Changelog. Allow them in the Settings app, then turn this on again."

  /// Replaces this phone's reminders and daily prompts from a fresh read,
  /// within iOS's limit on waiting notifications (`NotificationPlan`).
  /// Offline, the reminders scheduled stay and the prompts are topped up
  /// from the last `/v1/me`; a token that can't read Upcoming clears its
  /// reminders. One rebuild at a time, so an older read never lands after a
  /// newer one, nor two add and take back the same notifications: asked
  /// for while one runs, it runs again after, and this returns once that
  /// is done.
  func updateReminders() async {
    if let running = remindersRun {
      remindersAgain = true
      return await running.value
    }
    let run = Task {
      repeat {
        remindersAgain = false
        await rebuildReminders()
      } while remindersAgain
      remindersRun = nil
    }
    remindersRun = run
    await run.value
  }

  private func rebuildReminders() async {
    let generation = remindersGeneration
    guard token != nil, remindersOn || promptOn else { return await stopReminders() }
    // A background launch that couldn't reach /v1/me doesn't know the
    // token's scopes or the days ahead yet, which is not the same as lacking
    // them: keep what is scheduled and try again later.
    guard let me else { return scheduleRefresh() }
    let allowed = await PhoneReminders.allowed()
    remindersProblem = remindersOn && !allowed ? Self.notificationsOff : nil
    promptProblem = promptOn && !allowed ? Self.notificationsOff : nil
    var answer: Reminders?
    var reminders: [PlannedReminder]? = []
    if remindersOn, me.token.scopes.contains("upcoming"), let client {
      do {
        answer = try await client.reminders()
        reminders = answer.map { ReminderPlan.plan($0, now: .now) }
      } catch {
        // Unreachable: what is waiting stays. Revoked, or no longer allowed
        // to read Upcoming: the reminders go.
        if !(error.signedOut || error.code == "scope_required") { reminders = nil }
      }
    }
    guard wantsNotifications(generation) else { return }
    let prompts = promptOn ? DailyPrompt.plan(me, reminders: answer, now: .now) : []
    await PhoneReminders.schedule(reminders: reminders, prompts: prompts) { self.wantsNotifications(generation) }
    if wantsNotifications(generation) { scheduleRefresh() }
  }

  /// Whether an update begun at `generation` still speaks for the toggles.
  private func wantsNotifications(_ generation: Int) -> Bool {
    generation == remindersGeneration && token != nil && (remindersOn || promptOn)
  }

  private func stopReminders() async {
    await PhoneReminders.clear()
    scheduleRefresh()
  }

  /// A background refresh for as long as this phone is signed in: at least
  /// daily, so the widgets move on to each day's version without the app
  /// being opened; more often for reminders and the prompt, and for
  /// activity, which only a refresh reads; and as soon as Release Notes
  /// allows while notes wait to go. None once signed out.
  private func scheduleRefresh() {
    guard token != nil else { return PhoneReminders.cancelRefresh() }
    var after: TimeInterval = !activityNotices.isEmpty ? 3600 : remindersOn || promptOn ? 6 * 3600 : 12 * 3600
    if let queueAfter { after = min(after, max(Self.soonestRetry, queueAfter.timeIntervalSinceNow)) }
    PhoneReminders.askForRefresh(after: after)
  }

  /// The soonest a background refresh is asked for to send what waits.
  static let soonestRetry: TimeInterval = 15 * 60

  /// Sets when the queue next wants a try, after `stopped` (no sooner than
  /// Release Notes asked: a day's limit runs to midnight UTC), and asks
  /// for a refresh to fit.
  private func retryLater(_ stopped: APIError?) {
    queueAfter = waiting.contains { $0.refusal == nil && !isHeld($0) }
      ? .now.addingTimeInterval(max(Self.soonestRetry, stopped?.retryAfter ?? 0)) : nil
    scheduleRefresh()
  }

  /// iOS's background refresh, which may start the app without a window:
  /// read who this is, send what waits, read the reminders again, and look
  /// for activity to tell of.
  func backgroundRefresh() async {
    if token == nil, let kept = tokens.read() { token = kept }
    beginAccounts()
    guard let client else { return await endReminders() }
    do {
      let fresh = try await client.me()
      await took(fresh, from: client)
      guard holds(client) else { return }
      await readSoon()
      guard holds(client) else { return }
      updateWidgets()
    } catch {
      // A revoked or expired token signs out here as it would on screen.
      if error.signedOut {
        handle(error, from: client)
        // Awaited: iOS suspends the app as soon as this returns.
        return await updateReminders()
      }
    }
    // Not before Release Notes said to try again (a day's limit runs to
    // midnight UTC): a refresh that came for the widgets, reminders or
    // activity sends nothing then. Opening the app always tries.
    if queueAfter.map({ $0 <= .now }) ?? true { await send() }
    await updateReminders()
    await notifyActivity()
  }

  // MARK: Activity notifications

  /// The newest activity row already told of (or passed over), kept on this
  /// phone only, apart from Activity's "since you last looked".
  static let activityCursor = "activity.notified"

  func setActivityNotice(_ kind: ActivityNoticeKind, _ on: Bool) async {
    activityProblem = nil
    if on, !(await PhoneReminders.ask()) {
      activityProblem = Self.notificationsOff
      return
    }
    let wasOff = activityNotices.isEmpty
    if on { activityNotices.insert(kind) } else { activityNotices.remove(kind) }
    defaults.set(activityNotices.map(\.rawValue).sorted(), forKey: "activity.notices")
    // Turned on: only what happens from now on is news.
    if activityNotices.isEmpty || wasOff { defaults.removeObject(forKey: Self.activityCursor) }
    if wasOff, !activityNotices.isEmpty { await startActivityCursor() }
    scheduleRefresh()
  }

  /// Marks the newest row as seen, telling of nothing before it.
  private func startActivityCursor() async {
    guard let client, me?.token.scopes.contains("activity") == true,
          let page = try? await client.activity(kinds: ActivityNotices.families, limit: 1), holds(client) else { return }
    defaults.set(page.items.first?.id ?? "", forKey: Self.activityCursor)
  }

  /// Reads what happened since the last look and shows the kinds chosen.
  /// Rows past the first 100 new ones are passed over, with their kinds
  /// already summed in what shows.
  func notifyActivity() async {
    let wanted = activityNotices
    guard !wanted.isEmpty, let client, let me, me.token.scopes.contains("activity") else { return }
    guard let cursor = defaults.string(forKey: Self.activityCursor) else { return await startActivityCursor() }
    let page: ActivityPage
    do {
      page = try await client.activity(after: cursor.isEmpty ? nil : cursor, kinds: ActivityNotices.families, limit: 100)
    } catch {
      if error.signedOut { handle(error, from: client) }
      return
    }
    // Turned off, or signed out, while the read was out.
    guard activityNotices == wanted, holds(client), defaults.string(forKey: Self.activityCursor) == cursor else { return }
    if let next = ActivityNotices.cursor(after: page.items, previous: cursor) { defaults.set(next, forKey: Self.activityCursor) }
    guard await PhoneReminders.allowed(), holds(client) else { return }
    await PhoneReminders.show(ActivityNotices.notices(for: page.items, tokenName: me.token.name, wanted: wanted))
  }

  // MARK: Upcoming

  /// Upcoming needs the `upcoming` scope, as reminders do. The app never
  /// changes a token's scopes; the web makes a new token.
  var canKeepUpcoming: Bool { canRemind }

  func upcoming() async throws(APIError) -> UpcomingList {
    guard let client else { throw .notSignedIn }
    do throws(APIError) {
      let list = try await client.upcoming()
      guard holds(client) else { throw APIError.notSignedIn }
      soon = WidgetSnapshot.soonest(list.entries)
      updateWidgets()
      return list
    } catch {
      if error.signedOut { handle(error, from: client) }
      throw error
    }
  }

  /// Saves at once, under the key the caller holds for this request, so a
  /// Save tapped again after a lost answer is the same save. Upcoming isn't
  /// queued: a change is made from a revision, and a refusal (a city the
  /// search doesn't know) is for the person to fix there and then.
  func saveUpcoming(_ batch: UpcomingBatch, idempotencyKey: String?) async throws(APIError) -> UpcomingSaved {
    guard let client else { throw .notSignedIn }
    do throws(APIError) {
      let saved = try await client.saveUpcoming(batch, idempotencyKey: idempotencyKey)
      guard holds(client) else { throw APIError.notSignedIn }
      if !batch.dryRun { Task { await updateReminders() } }
      return saved
    } catch {
      if error.signedOut { handle(error, from: client) }
      throw error
    }
  }

  func deleteUpcoming(_ entry: UpcomingEntry, idempotencyKey: String) async throws(APIError) {
    guard let client else { throw .notSignedIn }
    do throws(APIError) {
      try await client.deleteUpcoming(id: entry.id, revision: entry.revision, idempotencyKey: idempotencyKey)
      guard holds(client) else { throw APIError.notSignedIn }
      Task { await updateReminders() }
    } catch {
      if error.signedOut { handle(error, from: client) }
      throw error
    }
  }

  // MARK: Widgets

  /// The next Upcoming dates the widgets show: kept from the last read, so
  /// a read that fails leaves them be. Nil for a token that can't read
  /// Upcoming.
  @ObservationIgnored private var soon: [WidgetSnapshot.Soon]? = WidgetSnapshot.load()?.upcoming

  private func readSoon() async {
    guard let client, me?.token.scopes.contains("upcoming") == true else {
      soon = nil
      return
    }
    if let list = try? await client.upcoming(), holds(client) { soon = WidgetSnapshot.soonest(list.entries) }
  }

  /// Writes what the widgets show to the App Group, and has them drawn
  /// again when it changed. Never a note's words.
  private func updateWidgets() {
    guard let me else { return }
    let snapshot = WidgetSnapshot(me: me, soon: soon)
    guard snapshot != WidgetSnapshot.load() else { return }
    snapshot.save()
    WidgetCenter.shared.reloadAllTimelines()
  }

  // MARK: Writing

  /// Not while a moment or a file goes in: a commit then would send part of
  /// it, and the rest would land in the next draft, on today.
  var canCommit: Bool {
    !addingMoment && !loadingFiles && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftFiles.isEmpty)
  }

  /// Queues the draft with the moment it was typed, then tries to send. If
  /// the phone can't keep the queue, the words, files and place go back.
  func commit() async {
    guard !addingMoment, !loadingFiles else { return }
    let typed = draft
    let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    let files = draftFiles
    guard !text.isEmpty || !files.isEmpty else { return }
    // The field's tags, then the sticky one; the #words come after them.
    let field = draftTags
    let tags = Hashtags.merge(field, stickyTag.map { [$0] } ?? [])
    let stamp = Timestamp.string(.now)
    // The draft as it is, kept with the note it is becoming, so a launch
    // after the app ended mid-commit can tell whether that note reached
    // the queue.
    let handing = Draft(text: typed, files: files, spot: spot, here: here, venue: venue, spotAt: spotAt, placeOff: placeOff,
                        placeFromMoment: placeFromMoment, day: day, tags: field,
                        handover: Draft.Handover(text: text, writtenAt: stamp))
    if draftRestored && !drafts.save(handing) {
      problem = Self.notKept
      return
    }
    committing += 1
    let began = draftGeneration
    let placed = (spot: placeOff ? nil : spot, here: here, venue: venue, spotAt: spotAt, fromMoment: placeFromMoment)
    // A moment's day, while it is still before today; without `/v1/me` yet,
    // as it was when the moment was picked.
    let filedDay = day
    let date = filedDay.flatMap { day in me.map { day < $0.today ? day : nil } ?? day }
    guard let operation = handing.operation(date: date, writtenAt: stamp, tags: tags) else {
      committing -= 1
      return
    }
    draft = ""
    draftFiles = []
    draftTags = []
    day = nil
    momentNotice = nil
    // With "Add where I am" on, the next note within ten minutes takes the
    // same place; a Here asked for once, or a moment's place, goes with
    // this note alone.
    if hereByDefault && !placed.fromMoment {
      placeOff = false
      spotLeft = spot != nil
    } else {
      clearPlace(off: false)
      // A Here still finding the phone was for this note, not the next.
      placeAsk += 1
    }
    let item: OutboxItem
    do {
      item = try await outbox.enqueue(operation, account: account)
    } catch {
      // Signed out meanwhile: the draft this would put back was dropped.
      guard began == draftGeneration else {
        committing -= 1
        keepDraft()
        outbox.removeFiles(files)
        return
      }
      draft = draft.isEmpty ? typed : typed + "\n" + draft
      draftFiles = files + draftFiles
      draftTags = Hashtags.merge(field, draftTags)
      spotLeft = false
      if spot == nil, let kept = placed.spot {
        spot = kept
        here = placed.here
        venue = placed.venue
        spotAt = placed.spotAt
        placeFromMoment = placed.fromMoment
      }
      if day == nil { day = filedDay }
      committing -= 1
      keepDraft()
      problem = Self.notKept
      return
    }
    // In the queue: what is kept now is what's left in the box.
    committing -= 1
    keepDraft()
    for file in files { thumbnails[file.id] = nil }
    waiting = await outbox.waiting
    // Here is still naming this spot: that answer names the note, then sends.
    if let spot = placed.spot, placed.here?.place == nil, naming == spot {
      waitingOnName.append(item.id)
      return
    }
    await send()
  }

  /// Why Changelog signed itself out, for the sign-in screen.
  static func signedOutReason(_ error: APIError) -> String {
    switch error.code {
    case "token_revoked": "This phone's token was revoked, so Changelog signed out. Sign in again."
    case "token_expired": "This phone's token expired, so Changelog signed out. Sign in again."
    default: error.message
    }
  }

  static let notKept = "This phone couldn't save that to send, so nothing was sent. Free up some space and try again."

  /// Queues any other write, so it goes under one key however many times it
  /// is sent. False when the phone couldn't keep it.
  private func queue(_ operation: OutboxOperation) async -> Bool {
    do {
      try await outbox.enqueue(operation, account: account)
    } catch {
      problem = Self.notKept
      return false
    }
    waiting = await outbox.waiting
    await send()
    return true
  }

  /// Takes in notes shared from other apps that the share extension left.
  private func adoptShares() async {
    await ShareInbox.shared?.adopt(into: outbox)
    waiting = await outbox.waiting
  }

  func send() async {
    guard let client, let recipient else { return }
    await adoptShares()
    // Each write checks first that the token is still this phone's: signed
    // out (or in again) meanwhile, the rest wait for the new session, and
    // the stop (a 401) is never shown.
    let outbox = self.outbox
    let run = Task {
      await outbox.flush(for: recipient, prepare: { item, folder throws(APIError) in
        guard await self.holds(client) else { throw .notSignedIn }
        return try await client.prepare(item, files: folder)
      }) { item throws(APIError) in
        guard await self.holds(client) else { throw .notSignedIn }
        return try await client.perform(item)
      }
    }
    // A send under way when the app goes to the background finishes there.
    // Out of time, it is cancelled, and the note it was sending waits under
    // the same key.
    let time = BackgroundTime("Send notes") { run.cancel() }
    let report = await run.value
    time.end()
    waiting = await outbox.waiting
    // Signed out, or in again, while it went: its answers were for a session
    // that has ended. What still waits goes with the new token.
    guard holds(client) else {
      if token != nil { await send() }
      return
    }
    retryLater(report.stopped)
    for sent in report.sent {
      if case .pinned(let answer) = sent.result { tags = answer }
    }
    for receipt in report.filed { versions[receipt.note.date] = receipt.note.version }
    // Filed, in an answer this build couldn't read: no version to show, so
    // `/v1/me` says whether today has a note now.
    let unread = report.sent.contains { $0.item.isNote && $0.result == .done }
    if unread, report.filed.isEmpty {
      toast = "Filed."
      if let fresh = try? await client.me(), holds(client) {
        await took(fresh, from: client)
        guard holds(client) else { return }
        updateWidgets()
      }
    }
    if let last = report.filed.last {
      lastFiled = last
      let badges = report.filed.flatMap { $0.unlocked ?? [] }
      toast = badges.isEmpty ? "Filed in \(last.note.version)." : "Unlocked: \(badges.map(\.name).joined(separator: ", "))"
      if report.filed.contains(where: { $0.note.date == me?.today }) {
        me?.wroteToday = true
        updateWidgets()
      }
      // Written today: today's prompt has nothing left to ask.
      if promptOn, report.filed.contains(where: { $0.note.date == me?.today }), let today = me?.today {
        PhoneReminders.takeBack([DailyPrompt.id(today)])
      }
    }
    // A stop reported with the app off the screen changes nothing anyone sees.
    let onScreen = UIApplication.shared.applicationState == .active
    if report.sent.contains(where: { $0.item.isCheckIn }) { checkInChanges += 1 }
    if report.sent.contains(where: { $0.item.text != nil || $0.item.changesFiles || $0.result == .deleted || ($0.item.isCheckIn && onScreen) }) {
      changes += 1
      await loadToday()
      guard holds(client) else { return }
    }
    // Asked for by a tap, so it says so; a visit iOS reported never does. At a
    // place the owner ignores nothing was kept, and it says that instead.
    if let tap = report.sent.last(where: \.item.isTap) {
      switch tap.result {
      case .checkedIn(let stay): toast = "Checked in at \(CheckInWords.stopName(stay.label))."
      case .notKept(let place): toast = CheckInWords.notKept(at: place)
      default: toast = "Checked in."
      }
    }
    if let stopped = report.stopped { handle(stopped, from: client) }
  }

  /// Whether `client` holds the token this phone is signed in with.
  private func holds(_ client: APIClient) -> Bool { client.token == token && client.signInID == readSession.id }

  // MARK: Whose notes

  /// Set once the notes an earlier build queued have their account, or
  /// can't have one (no token at launch, or signed out first).
  static let stampedKey = "outbox.accounts"

  /// At launch: the account kept is the signed-in token's, since it is
  /// kept at each read of `/v1/me` and a new token is read before it is
  /// kept. Notes an earlier build queued carry none; they wait for this
  /// token's first read.
  private func beginAccounts() {
    guard !accountsBegun else { return }
    accountsBegun = true
    account = token.flatMap { AccountBinding.draftAccount(for: $0, in: defaults) }
    guard !defaults.bool(forKey: Self.stampedKey) else { return }
    if let token { unstamped = token } else { defaults.set(true, forKey: Self.stampedKey) }
  }

  /// What each read of `/v1/me` tells: who this is and whose notes go. The
  /// first read by a token an earlier build left signed in stamps that
  /// build's notes, and its extension's shares, with this account: they were
  /// written under this token.
  private func took(_ fresh: Me, from client: APIClient) async {
    guard holds(client) else { return }
    me = fresh
    account = fresh.account
    await leaveDraft(to: fresh.account)
    guard holds(client) else { return }
    AccountBinding.save(fresh.account, for: client.token, in: defaults)
    AccountBinding.save(fresh.account, for: client.token, in: AppGroup.defaults)
    guard let unstamped else { return }
    // Another token signed in since: nothing says whose those notes were.
    guard client.token == unstamped else { return endStamping() }
    // A server before API 1.4.0: nothing to stamp them with yet.
    guard let account = fresh.account else { return }
    await adoptShares()
    guard holds(client), self.unstamped != nil else { return }
    // Unsaved, they wait, and the next read stamps them.
    guard (try? await outbox.stamp(unknownWith: account)) != nil else { return }
    guard holds(client) else { return }
    endStamping()
    waiting = await outbox.waiting
  }

  /// The account signed out by its token ending, whose draft and sticky tag
  /// stayed for it to sign in again.
  private static let draftOwnerKey = "draft.account"

  /// The account now signed in is another than the one the draft was
  /// written in: its note goes to the queue under that account, where Log
  /// holds it and asks before it goes anywhere (as every note written under
  /// another account), and the box and the sticky tag start clean.
  private func leaveDraft(to account: String?) async {
    guard let owner = defaults.string(forKey: Self.draftOwnerKey), let account, draftRestored else { return }
    if owner != account {
      let stamp = Timestamp.string(.now)
      let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
      let left = Draft(text: draft, files: draftFiles, spot: spot, here: here, venue: venue, spotAt: spotAt, placeOff: placeOff,
                       placeFromMoment: placeFromMoment, day: day, tags: draftTags,
                       handover: Draft.Handover(text: words, writtenAt: stamp))
      let stuck = sticky
      let tags = Hashtags.merge(draftTags, stickyTag.map { [$0] } ?? [])
      if let operation = left.operation(date: day, writtenAt: stamp, tags: tags) {
        // As in `commit()`: kept with the note it is becoming, so a launch
        // after the app ended here never queues it a second time.
        guard drafts.save(left) else {
          problem = Self.notKept
          return
        }
        committing += 1
        // The queue has the files from here.
        draftFiles = []
        dropDraft()
        guard (try? await outbox.enqueue(operation, account: owner)) != nil else {
          // The phone is full: back in the box, and the next read tries.
          draft = draft.isEmpty ? left.text : left.text + "\n" + draft
          draftFiles = left.files + draftFiles
          draftTags = Hashtags.merge(left.tags, draftTags)
          if spot == nil {
            spot = left.spot
            here = left.here
            venue = left.venue
            spotAt = left.spotAt
            placeOff = left.placeOff
            placeFromMoment = left.placeFromMoment
          }
          if day == nil { day = left.day }
          if sticky == nil { sticky = stuck }
          committing -= 1
          keepDraft()
          problem = Self.notKept
          return
        }
        committing -= 1
        keepDraft()
        waiting = await outbox.waiting
      } else {
        dropDraft()
      }
    }
    defaults.removeObject(forKey: Self.draftOwnerKey)
  }

  private func endStamping() {
    unstamped = nil
    defaults.set(true, forKey: Self.stampedKey)
  }

  /// Whose writes go now: this account's, once it is known. A server from
  /// before API 1.4.0 names no account, so everything goes, as then. Before
  /// a token whose account this phone never kept (an earlier build's) has
  /// read `/v1/me`, nothing goes.
  private var recipient: OutboxRecipient? {
    guard let token, me != nil || AccountBinding.verified(for: token, in: defaults) != nil else { return nil }
    if let account { return .account(account) }
    return me == nil ? nil : .anyone
  }

  /// Written while signed in to another account, or before signing in to
  /// this one: Log asks before it goes (Jamie, 2026-10-30).
  func isHeld(_ item: OutboxItem) -> Bool {
    recipient.map(item.isHeld(for:)) ?? false
  }

  /// "Send to this account": a held note goes under this account, at the
  /// owner's word, with its own key and its files posted again.
  func sendHere(_ item: OutboxItem) async {
    guard let account, item.canMove else { return }
    do { try await outbox.move(item.id, to: account) } catch {
      problem = Self.notKept
      return
    }
    waiting = await outbox.waiting
    await send()
  }

  /// Sends what waits each time the phone is back online while the app is
  /// open; in the background, a refresh does. For as long as the window is.
  func watchConnection() async {
    var online = true
    for await path in NWPathMonitor() {
      let now = path.status == .satisfied
      if now, !online, phase == .signedIn, UIApplication.shared.applicationState == .active { await send() }
      online = now
    }
  }

  func discard(_ item: OutboxItem) async {
    if await outbox.discard(item.id) == false { problem = Self.notKept }
    waiting = await outbox.waiting
  }

  /// A refused note or edit, fixed by hand: a note with the files it still
  /// goes with, an edit from the revision read again. False when the phone
  /// couldn't keep it.
  func retry(_ item: OutboxItem, text: String, keeping files: Set<UUID>? = nil, revision: String? = nil) async -> Bool {
    do { try await outbox.retry(item.id, text: text, keeping: files, revision: revision) } catch {
      problem = Self.notKept
      return false
    }
    waiting = await outbox.waiting
    await send()
    return true
  }

  func clearToast() { toast = nil }

  // MARK: Keeping the draft

  /// Keeps the draft a moment after it last changed, so typing doesn't
  /// write on every letter.
  private func keepDraftSoon() {
    guard draftRestored, committing == 0 else { return }
    keeping?.cancel()
    keeping = Task {
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { keepDraft() }
    }
  }

  /// Keeps the draft now: as the app leaves the screen, and once a commit
  /// has put it in the queue. Never logged; a draft the phone can't write
  /// is still in the box.
  func keepDraft() {
    keeping?.cancel()
    guard draftRestored, committing == 0 else { return }
    drafts.save(Draft(text: draft, files: draftFiles, spot: spot, here: here, venue: venue, spotAt: spotAt, placeOff: placeOff,
                      placeFromMoment: placeFromMoment, day: day, tags: draftTags))
  }

  /// Puts back the draft a run that ended left, and its photos' pictures.
  private func restoreDraft() async {
    guard !draftRestored else { return }
    defer { draftRestored = true }
    guard let kept = await drafts.load(filesIn: outbox) else { return }
    draft = kept.text
    draftFiles = kept.files
    spot = kept.spot
    here = kept.here
    venue = kept.venue
    spotAt = kept.spotAt
    placeOff = kept.placeOff
    placeFromMoment = kept.placeFromMoment
    day = kept.day
    draftTags = kept.tags
    spotLeft = spot != nil && kept.text.isEmpty && kept.files.isEmpty
    let outbox = self.outbox
    for file in kept.files where file.isPhoto {
      Task {
        let thumbnail = await Task.detached {
          outbox.url(for: file).flatMap { try? Data(contentsOf: $0) }.flatMap { MediaType.thumbnail($0) }
        }.value
        if draftFiles.contains(where: { $0.id == file.id }) { thumbnails[file.id] = thumbnail }
      }
    }
    // Ended before the phone was found: with "Add where I am" on, it is
    // found now, as for any draft begun.
    if spot == nil, token != nil { Task { await draftStarted() } }
  }

  // MARK: Files

  var canAddFiles: Bool { me?.token.scopes.contains("media:write") == true }
  var roomForFiles: Int { max(0, MediaType.maxFiles - draftFiles.count) }

  /// Files picked and not yet in the draft: a photo still coming from iCloud,
  /// or being kept. Commit waits for them.
  private var filesLoading = 0
  var loadingFiles: Bool { filesLoading > 0 }

  func loadingFile(_ load: () async -> Void) async {
    filesLoading += 1
    defer { filesLoading -= 1 }
    await load()
  }

  /// A photo from the library or the camera: JPEG, PNG, GIF and WebP as
  /// they are, anything else made a JPEG with its time and place kept.
  func addPhoto(_ data: Data?) async {
    guard roomForFiles > 0 else {
      problem = Self.tooManyFiles
      return
    }
    guard token != nil else { return }
    let began = draftGeneration
    switch await keepPhoto(data, number: draftFiles.filter(\.isPhoto).count + 1) {
    case .success(let kept):
      guard began == draftGeneration else { return outbox.removeFiles([kept.file]) }
      await added(kept.file, thumbnail: kept.thumbnail)
    case .failure(let refusal): problem = refusal.message
    }
  }

  func addRecording(_ data: Data) async {
    guard roomForFiles > 0 else {
      problem = Self.tooManyFiles
      return
    }
    guard token != nil else { return }
    let began = draftGeneration
    switch await keepRecording(data, number: draftFiles.filter(\.isRecording).count + 1) {
    case .success(let file):
      guard began == draftGeneration else { return outbox.removeFiles([file]) }
      await added(file, thumbnail: nil)
    case .failure(let refusal): problem = refusal.message
    }
  }

  private func added(_ file: QueuedFile, thumbnail: CGImage?) async {
    draftFiles.append(file)
    thumbnails[file.id] = thumbnail
    problem = nil
    // Not waited for: the file is in, and Commit can go.
    Task { await draftStarted() }
  }

  /// Why a file wasn't kept, in words for the person.
  struct FileRefused: Error {
    let message: String
  }

  static let tooManyFiles = "A note holds up to \(MediaType.maxFiles) files."

  /// A photo kept in the queue's folder, ready for a note, with its small
  /// copy: JPEG, PNG, GIF and WebP as they are, anything else made a JPEG
  /// with its time and place kept. Nothing holds it until a note does.
  func keepPhoto(_ data: Data?, number n: Int) async -> Result<(file: QueuedFile, thumbnail: CGImage?), FileRefused> {
    let made = await Task.detached { () -> (data: Data, type: String, thumbnail: CGImage?)? in
      guard let data, let photo = MediaType.photo(data) else { return nil }
      return (photo.data, photo.type, MediaType.thumbnail(photo.data))
    }.value
    guard let made else { return .failure(FileRefused(message: "That photo couldn't be read.")) }
    return await keepFile(made.data, type: made.type, name: "Photo \(n).\(MediaType.fileExtension(made.type))")
      .map { ($0, made.thumbnail) }
  }

  /// A voice memo kept in the queue's folder, ready for a note.
  func keepRecording(_ data: Data, number n: Int) async -> Result<QueuedFile, FileRefused> {
    await keepFile(data, type: "audio/mp4", name: n == 1 ? "Voice memo.m4a" : "Voice memo \(n).m4a")
  }

  private func keepFile(_ data: Data, type: String, name: String) async -> Result<QueuedFile, FileRefused> {
    guard data.count <= MediaType.maxBytes else { return .failure(FileRefused(message: "That file is over 50 MB, the most a note keeps.")) }
    let file = QueuedFile(type: type, name: name, size: data.count)
    let outbox = self.outbox
    let kept = await Task.detached { () -> Bool in
      do { try outbox.keep(data, as: file); return true } catch { return false }
    }.value
    return kept ? .success(file) : .failure(FileRefused(message: Self.notKept))
  }

  /// Holds new files for an edit, and takes them off the phone if the edit
  /// goes unsaved, however it goes.
  func editFiles() -> EditFilesKept {
    EditFilesKept(outbox: outbox)
  }

  /// New files taken off an edit before it is saved.
  func removeKept(_ files: [QueuedFile]) {
    outbox.removeFiles(files)
  }

  func remove(_ file: QueuedFile) {
    draftFiles.removeAll { $0.id == file.id }
    thumbnails[file.id] = nil
    outbox.removeFiles([file])
  }

  // MARK: Here

  /// What the draft's place will be named, if it has one.
  var placeLabel: String? {
    guard !placeOff, spot != nil else { return nil }
    return venue ?? here?.place.label ?? (placeFromMoment ? "The moment's place" : "Here")
  }

  /// A new draft: with "Add where I am" on, find the phone now, while the
  /// words are typed, so the note never waits for it. A spot more than ten
  /// minutes old is found again.
  func draftStarted() async {
    // A moment's place, or a moment from another day, isn't where the
    // phone is now.
    guard hereByDefault, !placeOff, !locating, !placeFromMoment, day == nil else { return }
    let left = spotLeft
    spotLeft = false
    if let spotAt, spotAt > .now.addingTimeInterval(-600) { return }
    // The last note's place, and old: a note sent before the phone is found
    // goes without one rather than with that.
    if left { clearPlace(off: false) }
    await locate()
  }

  /// Finds the phone and has Release Notes name the spot, with the
  /// businesses nearby. Offline, the spot is kept and named when it sends.
  func locate() async {
    guard !locating else { return }
    finding += 1
    defer { finding -= 1 }
    placeAsk += 1
    let ask = placeAsk
    placeOff = false
    switch await Locator.spot() {
    case .denied:
      problem = "Location is off for Changelog. Allow it in the Settings app to add where you are."
    case .unavailable:
      problem = "This phone couldn't find where it is just now."
    case .spot(let found):
      // A moment's place, picked while the phone was found, stays.
      guard ask == placeAsk else { return }
      placeFromMoment = false
      await name(found)
    }
  }

  /// Has Release Notes name a spot, the phone's or a moment's, with the
  /// businesses nearby: one Here each time it is asked. Offline, the spot
  /// is kept and named when the note is sent.
  private func name(_ found: Spot, venue chosen: String? = nil) async {
    spot = found
    spotLeft = false
    spotAt = .now
    here = nil
    venue = chosen
    guard let client else { return }
    naming = found
    let answer: Result<Here, APIError>
    do { answer = .success(try await client.here(found)) } catch { answer = .failure(error) }
    naming = nil
    let queued = waitingOnName
    waitingOnName = []
    switch answer {
    case .success(let named):
      // The owner may have left it off, or committed, while it was named.
      if spot == found { here = named }
      for id in queued { await outbox.name(id, spot: found, place: named.place) }
    case .failure(let error):
      if error.signedOut { return handle(error, from: client) }
      // Offline: the note names its spot as it sends.
      guard !error.retryable || error.status == 429 else { break }
      // Nowhere a city can be named (at sea), or the day's spots used.
      if spot == found { clearPlace(off: true) }
      problem = error.message
      for id in queued { await outbox.name(id, spot: found, place: nil) }
    }
    if !queued.isEmpty {
      waiting = await outbox.waiting
      await send()
    }
  }

  // MARK: Moments

  /// Puts a moment picked in Moments in the draft, and sends nothing: its
  /// lines in the box, its photos as the photo picker's are, its day, and
  /// its place named by Here as the location button's is (once a pick).
  /// What it left out (a video) is said beside the draft, never in it.
  func addMoment(_ moment: Moment) async {
    guard !addingMoment else { return }
    addingMoment = true
    let found = await put(moment)
    addingMoment = false
    // Named once the moment is in, so Commit can go meanwhile, as with the
    // location button: a note committed first names its spot with this.
    guard let found, spot == found, placeFromMoment else { return }
    finding += 1
    defer { finding -= 1 }
    await name(found)
  }

  /// The moment's day, place, lines and photos, into the draft, all before
  /// Commit can go again; its place's spot, for Here to name.
  private func put(_ moment: Moment) async -> Spot? {
    let zone = me.flatMap { TimeZone(identifier: $0.tz) } ?? .current
    guard let today = me?.today ?? Moment.day(of: .now, in: zone) else { return nil }
    let made = moment.draft(today: today, timeZone: zone, room: roomForFiles, canAddFiles: canAddFiles)
    momentNotice = made.notice
    guard !made.isEmpty else { return nil }
    day = made.day
    // The place before the words and photos, so "Add where I am" doesn't
    // find the phone as they start the draft.
    if let found = made.spot {
      placeAsk += 1
      placeOff = false
      placeFromMoment = true
      spot = found
      spotAt = .now
      here = nil
      venue = nil
    }
    if !made.lines.isEmpty {
      let lines = made.lines.joined(separator: "\n")
      if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        draft = lines
      } else {
        draft += (draft.hasSuffix("\n") ? "" : "\n") + lines
      }
    }
    // One photo after another, each read off the main actor.
    let began = draftGeneration
    for url in made.photos {
      let data = await Task.detached { try? Data(contentsOf: url) }.value
      guard began == draftGeneration else { return nil }
      await addPhoto(data)
    }
    return made.spot
  }

  /// The version of the day the draft files to, when the app has seen it.
  var dayVersion: String? {
    day.flatMap { day in me?.version(on: day) ?? versions[day] }
  }

  /// "File to today", from the day's menu.
  func fileToToday() {
    day = nil
  }

  /// A business nearby, or nil for the neighbourhood or city alone.
  func pick(venue name: String?) {
    venue = name
  }

  /// Leaves the place off this draft (`off`), or clears it once a note took it.
  func clearPlace(off: Bool = true) {
    spot = nil
    here = nil
    venue = nil
    spotAt = nil
    spotLeft = false
    placeOff = off
    placeFromMoment = false
  }

  // MARK: Reading

  /// This token may read every note, so the Notes tab opens.
  var readsNotes: Bool { me?.token.readsAll == true }
  /// Reading is open: the token may, and the lock, if on, is off for now.
  var readingOpen: Bool { readsNotes && (!lockOn || unlocked) }
  /// The lock is keeping reading closed. Never for a token that can't read:
  /// that one's own notes are all it ever had, and they stay.
  var readingLocked: Bool { readsNotes && !readingOpen }

  /// Asks Face ID, and reads again what the lock kept back.
  func unlockReading() async {
    let started = readSession
    guard lockOn, !unlocked, await ReadingLock.confirm("Open your notes"), started == readSession else { return }
    unlocked = true
    await loadToday()
  }

  /// The app has left the screen: reading closes until Face ID says yes, and
  /// what the lock keeps back is no longer held.
  func lockReading() {
    guard lockOn else { return }
    unlocked = false
    readSession.lock()
    todayGeneration += 1
    todayNotes = todayNotes.filter { $0.mine == true }
    PreviewFiles.sweep()
  }

  /// Turning the lock on or off each asks Face ID first, so someone holding
  /// an unlocked phone can't simply turn it off.
  func setLock(_ on: Bool) async {
    let started = readSession
    guard on != lockOn, await ReadingLock.confirm(on ? "Lock your notes" : "Stop locking your notes"), started == readSession else { return }
    lockOn = on
    // Just proved, so it stays open until the app next leaves the screen.
    unlocked = on
    defaults.set(on, forKey: "reading.lock")
  }

  /// Reads through this phone's token. One that no longer works signs out;
  /// any other failure is for the screen to say.
  func reading<T>(_ read: (APIClient) async throws(APIError) -> T) async throws(APIError) -> T {
    guard let client else { throw .notSignedIn }
    let started = readSession
    let answer: T
    do { answer = try await read(client) } catch {
      try readSession.check(started)
      if error.signedOut { handle(error, from: client) }
      throw error
    }
    // Cancellation and a lock are local events. Only an actual response
    // from this session can end the sign-in.
    try readSession.check(started)
    return answer
  }

  /// Whether a note can be changed from this phone: any note with `notes:all`,
  /// else only the notes this token wrote.
  func canChange(_ note: NoteDetail) -> Bool {
    me?.token.changesAll == true || note.mine == true
  }

  /// A note's file, through a session that keeps nothing on disk: the address
  /// it came with, or a fresh one when that has run out (ten minutes).
  func fileData(_ file: NoteFileEntry, of note: NoteDetail, thumb: Bool) async -> Data? {
    let started = readSession
    guard let client, readingOpen || note.mine == true else { return nil }
    func fetch(_ address: String?) async -> Data? {
      // The service's addresses are whole; the dev server's are paths on it.
      guard let address, let url = URL(string: address, relativeTo: client.baseURL)?.absoluteURL,
            let (data, response) = try? await Self.fileSession.data(from: url),
            started == readSession, holds(client), readingOpen || note.mine == true, !Task.isCancelled,
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
      return data
    }
    if let data = await fetch(thumb ? file.thumb?.url : file.url) { return data }
    guard started == readSession, !Task.isCancelled else { return nil }
    let fresh = try? await client.fileAddress(date: note.date, id: note.id, n: file.n, thumb: thumb)
    guard started == readSession, !Task.isCancelled else { return nil }
    return await fetch(fresh?.url)
  }

  private nonisolated static let fileSession = URLSession(configuration: .ephemeral)

  /// A change to this note waits to send, so what shows may be behind it.
  func hasChangeWaiting(_ note: NoteDetail) -> Bool {
    waiting.contains { $0.changing.map { $0.date == note.date && $0.id == note.id } ?? false }
  }

  /// This note's delete waits to send, so it is gone as far as the owner goes.
  func isBeingDeleted(_ note: NoteDetail) -> Bool {
    waiting.contains { item in
      if case .delete(let date, let id) = item.operation { date == note.date && id == note.id } else { false }
    }
  }

  // MARK: Changing a note

  /// Whether a row is a note this phone's token wrote.
  func isMine(_ item: ActivityItem) -> Bool {
    me.map { TodayWords.isMine(item, token: $0.token) } ?? false
  }

  /// Whether Today's row can be edited or deleted from here: a note this token
  /// wrote, or any note while reading is open and the token may change them.
  func canChange(_ item: ActivityItem) -> Bool {
    guard item.kind == "note.added", item.note != nil else { return false }
    return isMine(item) || (readingOpen && me?.token.changesAll == true)
  }

  /// What a row of Today said: a note this token wrote, or with reading open
  /// any note, once its words have been read. Only Log shows them.
  func words(of item: ActivityItem) -> String? {
    guard item.kind == "note.added", let id = item.note else { return nil }
    if readsNotes { return todayNotes.first { $0.id == id }?.plainWords }
    return isMine(item) ? todayWords[id] : nil
  }

  /// Reads a note, to show it or edit it. A token that no longer works signs
  /// out; any other failure is for the screen to say.
  func load(date: String, id: String, urls: Bool = false) async throws(APIError) -> NoteDetail {
    try await reading { (client) async throws(APIError) in try await client.note(date: date, id: id, urls: urls) }
  }

  /// Queues an edit to a note's words and files, all of it or none, and
  /// sends it. `queued` runs the moment it is safely queued, before it goes:
  /// from then on its new files are the queue's. False when the phone
  /// couldn't keep it; a refusal shows under Waiting to send.
  func change(_ change: NoteChange, queued: () -> Void = {}) async -> Bool {
    guard !change.isEmpty else {
      queued()
      return true
    }
    do {
      try await outbox.enqueue(change.operations, account: account)
    } catch {
      problem = Self.notKept
      return false
    }
    queued()
    waiting = await outbox.waiting
    await send()
    return true
  }

  func delete(_ item: ActivityItem) async {
    guard let day = item.day, let id = item.note else { return }
    _ = await queue(.delete(date: day, id: id))
  }

  func delete(_ note: NoteDetail) async {
    _ = await queue(.delete(date: note.date, id: note.id))
  }

  // MARK: Tags

  /// A tag from the row: on the draft, it comes off, its #words too (call 1);
  /// off, it goes in the tags field.
  func toggle(_ tag: Tag) {
    if draftChips.contains(where: { $0.key == tag.key }) { removeTag(tag) } else { addTag(tag) }
  }

  /// A tag in the draft's tags field. A 21st is refused, saying why; one the
  /// draft has already, by any spelling, stays as it is.
  func addTag(_ tag: Tag) {
    guard !draftChips.contains(where: { $0.key == tag.key }) else { return }
    guard draftChips.count < Hashtags.maxTags else {
      problem = TagRefusal.many.said
      return
    }
    draftTags.append(tag)
  }

  /// Takes a tag off the draft: out of its field, and its #words out of the
  /// words, with the space beside each (call 1).
  func removeTag(_ tag: Tag) {
    draftTags.removeAll { $0.key == tag.key }
    if Hashtags.contains(tag.key, in: draft) { draft = Hashtags.removing(tag.key, from: draft) }
  }

  func toggleSticky(_ tag: Tag) {
    sticky = stickyTag?.key == tag.key ? nil : tag.name
  }

  /// Shows the new pins at once; they go by name, and Release Notes' answer
  /// replaces them.
  func setPinned(_ pinned: [Tag]) async {
    let before = tags
    tags?.pinned = pinned.map(\.key)
    tags?.pinnedNames = pinned.map(\.name)
    if !(await queue(.pins(pinned.map(\.name)))) { tags = before }
  }

  /// Every tag, by its latest name, with how many notes, Upcoming dates and
  /// check-ins have it.
  func allTags() async throws(APIError) -> TagTotals {
    try await reading { (client) async throws(APIError) in try await client.allTags() }
  }

  // MARK: Check-ins

  /// Keeps a stop in the queue, then tries to send it. iOS may have started
  /// the app just for this, with no window and no `start()`, so it reads what
  /// it needs itself, as a background refresh does. False when it can't be
  /// kept yet: before the phone's first unlock, or with no room.
  func report(_ report: CheckInReport) async -> Bool {
    let time = BackgroundTime("Send a check-in") {}
    defer { time.end() }
    if token == nil { token = tokens.read() }
    guard token != nil else { return false }
    beginAccounts()
    do { try await outbox.enqueue(.checkIn(report), account: account) } catch { return false }
    waiting = await outbox.waiting
    await send()
    return true
  }

  /// Check in now: one fix, When In Use being enough, and a `tap` through the
  /// queue. Nil when it went or waits to; else what to say, beside the button.
  func checkInNow() async -> String? {
    guard !checkingIn else { return nil }
    checkingIn = true
    defer { checkingIn = false }
    let tapped = Date.now
    switch await Locator.spot() {
    case .denied:
      return "Location is off for Changelog. Allow it in the Settings app to check in."
    case .unavailable:
      return "This phone couldn't find where it is just now."
    case .spot(let found):
      guard await report(.tap(at: tapped, spot: found)) else { return Self.notKept }
      if waiting.contains(where: { $0.isTap && $0.refusal == nil }) { toast = "Check-in waiting to send." }
      return nil
    }
  }

  /// Check in now, from the control: there is no button beside it to say what
  /// went wrong, so the toast does.
  func checkInFromOutside() async {
    if let problem = await checkInNow() { toast = problem }
  }

  /// A page of stays, newest first, for the map.
  func checkInPage(before: String?) async throws(APIError) -> CheckInList {
    try await reading { (client) async throws(APIError) in try await client.checkIns(before: before) }
  }

  /// A page of the notes with a place of their own, for the map, or of the
  /// notes a search finds (API 1.19.0).
  func mapPins(_ search: NoteSearch?, after: String?) async throws(APIError) -> MapPinList {
    try await reading { (client) async throws(APIError) in try await client.mapPins(search, after: after) }
  }

  /// A stay by a row's day and any of its ids. The row has no spot, and `/v1`
  /// reads stays by day; the day before too, for a row about a stop that has
  /// since merged with one that began before midnight. Nil once it has gone.
  func checkIn(day: String, id: String) async throws(APIError) -> CheckIn? {
    let from = Day.date(day).flatMap { Day.calendar.date(byAdding: .day, value: -1, to: $0) }.map(Day.string) ?? day
    var stay: CheckIn?
    try await Pages.read({ (cursor) async throws(APIError) in
      try await reading { (client) async throws(APIError) in try await client.checkIns(from: from, to: day, before: cursor) }
    }, next: \.next) { page in
      stay = page.items.first { $0.answers(to: id) }
      return stay == nil
    }
    return stay
  }

  /// A name on this stay alone, or nil to take its own name off. At once, as
  /// Upcoming's saves are: it is made from a revision, and a refusal is for
  /// the owner to answer there and then.
  func name(_ stay: CheckIn, as name: String?, idempotencyKey: String) async throws(APIError) -> CheckIn {
    let changed = try await reading { (client) async throws(APIError) in
      try await client.nameCheckIn(id: stay.id, name: name, revision: stay.revision, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    return changed
  }

  /// A stay's whole list of tags, at once, as its name is.
  func tag(_ stay: CheckIn, with tags: [Tag], idempotencyKey: String) async throws(APIError) -> CheckIn {
    let changed = try await reading { (client) async throws(APIError) in
      try await client.tagCheckIn(id: stay.id, tags: tags, revision: stay.revision, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    return changed
  }

  /// Every stay with a tag, newest first, a page at a time to the last, as
  /// the web's tag page lists them all.
  func checkIns(tagged key: String) async throws(APIError) -> [CheckIn] {
    var stays: [CheckIn] = []
    try await Pages.read({ (cursor) async throws(APIError) in
      try await reading { (client) async throws(APIError) in try await client.checkIns(before: cursor, tag: key) }
    }, next: \.next) { page in
      stays += page.items
      return true
    }
    return stays
  }

  /// Remember this place: the name goes on the place, and this stop's own name
  /// comes off, or it would go on outranking the place. Saving a name has to
  /// show it, so where another place still wins here, the stop keeps the name
  /// as its own, as the web does. Each step has its own key, so saving again
  /// after a lost answer picks up where it stopped. Needs `notes:all`.
  func remember(_ stay: CheckIn, as name: String, idempotencyKey key: String) async throws(APIError) -> CheckIn {
    let place = try await reading { (client) async throws(APIError) in
      try await client.remember(name: name, lat: stay.lat, lon: stay.lon, idempotencyKey: key + "-place")
    }
    checkInChanges += 1
    guard var now = try await checkIn(day: stay.day, id: stay.id) else { return stay }
    if now.name != nil { now = try await self.name(now, as: nil, idempotencyKey: key + "-off") }
    if now.place != place.id { now = try await self.name(now, as: name, idempotencyKey: key + "-own") }
    return now
  }

  func delete(_ stay: CheckIn, idempotencyKey: String) async throws(APIError) {
    try await reading { (client) async throws(APIError) in
      try await client.deleteCheckIn(id: stay.id, idempotencyKey: idempotencyKey)
    }
    changes += 1
    await loadToday()
    // Last: an open page reads again on this, and it is about to close.
    checkInChanges += 1
  }

  /// Answers how many went. The places remembered stay.
  func deleteAllCheckIns(idempotencyKey: String) async throws(APIError) -> Int {
    let deleted = try await reading { (client) async throws(APIError) in
      try await client.deleteAllCheckIns(idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    changes += 1
    await loadToday()
    return deleted
  }

  func rememberedPlaces() async throws(APIError) -> [RememberedPlace] {
    try await reading { (client) async throws(APIError) in try await client.rememberedPlaces() }
  }

  func rename(_ place: RememberedPlace, as name: String, idempotencyKey: String) async throws(APIError) {
    _ = try await reading { (client) async throws(APIError) in
      try await client.renamePlace(id: place.id, name: name, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
  }

  func forget(_ place: RememberedPlace, idempotencyKey: String) async throws(APIError) {
    try await reading { (client) async throws(APIError) in
      try await client.forgetPlace(id: place.id, idempotencyKey: idempotencyKey)
    }
    // Forgetting an ignored place brings back the check-ins it hid.
    if place.ignored {
      changes += 1
      await loadToday()
    }
    checkInChanges += 1
  }

  /// One place, with how many check-ins are there, hidden ones too.
  func rememberedPlace(_ id: String) async throws(APIError) -> RememberedPlace {
    try await reading { (client) async throws(APIError) in try await client.rememberedPlace(id: id) }
  }

  /// Ignore this location, or stop: the check-ins there hide or show again,
  /// in Activity, Today and the map. At once, as the place's other changes are.
  func setIgnored(_ place: RememberedPlace, _ ignored: Bool, idempotencyKey: String) async throws(APIError) -> RememberedPlace {
    let changed = try await reading { (client) async throws(APIError) in
      try await client.setPlaceIgnored(id: place.id, ignored: ignored, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    changes += 1
    await loadToday()
    return changed
  }

  /// A place's whole list of tags: every new check-in there gets them. When
  /// it gains one, the answer counts the check-ins already there.
  func setTags(_ place: RememberedPlace, _ tags: [Tag], idempotencyKey: String) async throws(APIError) -> RememberedPlace {
    let changed = try await reading { (client) async throws(APIError) in
      try await client.setPlaceTags(id: place.id, tags: tags, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    return changed
  }

  /// Tags the check-ins already at a place, for the count shown; answers how
  /// many it tagged (call 6).
  func tagCheckIns(at place: RememberedPlace, with tags: [Tag], count: Int, idempotencyKey: String) async throws(APIError) -> Int {
    let tagged = try await reading { (client) async throws(APIError) in
      try await client.tagCheckIns(atPlace: place.id, tags: tags, count: count, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    return tagged
  }

  /// Delete existing check-ins here, for the count the owner was shown;
  /// answers how many went. The place stays.
  func deleteCheckIns(at place: RememberedPlace, count: Int, idempotencyKey: String) async throws(APIError) -> Int {
    let deleted = try await reading { (client) async throws(APIError) in
      try await client.deleteCheckIns(atPlace: place.id, count: count, idempotencyKey: idempotencyKey)
    }
    checkInChanges += 1
    changes += 1
    await loadToday()
    return deleted
  }

  /// The names for a stay's spot, asked for only when wanted: each is a lookup
  /// Release Notes pays for.
  func spotNames(_ stay: CheckIn) async throws(APIError) -> Here {
    try await reading { (client) async throws(APIError) in
      try await client.here(Spot(lat: stay.lat, lon: stay.lon, accuracyM: stay.accuracyM))
    }
  }

  /// Write about this: Log, ready to write, on the check-in's day and at its
  /// place, with its name as the venue if the owner gave it one, as a moment
  /// from an earlier day is. Nothing is sent, and the note has no link back.
  /// Capture is never locked, so this isn't either.
  func write(about stay: CheckIn) async {
    let today = me?.today
    day = today.map { stay.day < $0 ? stay.day : nil } ?? stay.day
    placeAsk += 1
    placeOff = false
    placeFromMoment = true
    momentNotice = nil
    AppRoute.shared.newNote()
    finding += 1
    defer { finding -= 1 }
    await name(Spot(lat: stay.lat, lon: stay.lon, accuracyM: stay.accuracyM), venue: stay.isNamed ? stay.label : nil)
  }

  // MARK: Activity

  func activity(before: String? = nil, kinds: [String] = []) async -> ActivityPage? {
    guard let client else { return nil }
    do { return try await client.activity(before: before, kinds: kinds) } catch { handle(error, from: client); return nil }
  }

  /// `used` is the client that got the answer: one for a token this phone no
  /// longer holds (signed out, or in again, while it was out) says nothing
  /// of this session, and never signs it out.
  private func handle(_ error: APIError, from used: APIClient? = nil) {
    if let used, !holds(used) { return }
    if error.signedOut {
      forget()
      problem = Self.signedOutReason(error)
    } else if error.status == 0 {
      problem = nil // Offline: notes wait in the queue, quietly.
    } else {
      problem = error.message
    }
  }
}

/// Time iOS gives a task to finish once the app goes to the background.
/// `expired` runs should that time run out first; the time ends then, or
/// at `end`, whichever comes first.
@MainActor
private final class BackgroundTime {
  private var id = UIBackgroundTaskIdentifier.invalid

  init(_ name: String, expired: @escaping @MainActor @Sendable () -> Void) {
    id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      expired()
      self?.end()
    }
  }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}
