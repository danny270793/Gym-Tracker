import Foundation
import GymCore
import Testing

@testable import GymData

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func root() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("gym-sync-\(UUID().uuidString)", isDirectory: true)
}

private func exercise(_ id: String, name: String = "Press") -> Exercise {
  Exercise(id: id, name: name, createdAt: when, updatedAt: when)
}

private func action(_ id: String, name: String = "Press", base: Date? = nil, fields: [String]? = nil) -> (LedgerAction, Exercise) {
  let e = exercise(id, name: name)
  let item = LedgerItem(
    entity: .exercise, op: .upsert, id: id, base: base, row: LedgerItem.exerciseRow(e), fields: fields, name: name)
  return (LedgerAction(label: "save exercise", items: [item]), e)
}

/// A server that answers from a script, and records what it received.
private actor FakeRemote: LedgerRemote {
  var pullError: Error?
  var outcomes: [Result<ApplyOutcome, Error>] = []
  var snapshot = LedgerSnapshot()
  private(set) var sent: [UUID] = []
  /// The base of the first item of each action, as it was when sent.
  private(set) var sentBases: [Date?] = []
  private(set) var pulls = 0
  /// Runs while an action is being sent, to queue another one meanwhile.
  var whileSending: (@Sendable () async -> Void)?

  func setWhileSending(_ hook: (@Sendable () async -> Void)?) { whileSending = hook }

  func setSnapshot(_ s: LedgerSnapshot) { snapshot = s }

  func script(pull: Error? = nil, outcomes: [Result<ApplyOutcome, Error>]) {
    pullError = pull
    self.outcomes = outcomes
  }

  func pullLedger() async throws -> LedgerSnapshot {
    pulls += 1
    if let pullError { throw pullError }
    return snapshot
  }

  func apply(_ action: LedgerAction) async throws -> ApplyOutcome {
    sent.append(action.id)
    if let hook = whileSending {
      whileSending = nil
      await hook()
    }
    sentBases.append(action.items.first?.base)
    guard !outcomes.isEmpty else { return .applied(stamps: [:]) }
    return try outcomes.removeFirst().get()
  }
}

@Suite struct LedgerSyncTests {
  @Test func queuedActionsAreSentAndLeaveTheOutbox() async throws {
    let remote = FakeRemote()
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))

    #expect(await sync.sync() == .synced)
    #expect(await sync.current.outbox.isEmpty)
    #expect(await remote.sent == [a.id])
    #expect(await sync.current.lastPulledAt != nil)
  }

  @Test func sendingAfterAWriteDoesNotDownloadEverythingAgain() async throws {
    let remote = FakeRemote()
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))

    #expect(await sync.sync(pull: false) == .synced)
    #expect(await remote.pulls == 0)
    #expect(await remote.sent == [a.id])
    // Still never pulled: the copy must not be put in front of the repository yet.
    #expect(await sync.current.lastPulledAt == nil)
  }

  @Test func aChangeQueuedWhileARunIsInProgressIsStillSent() async throws {
    let remote = FakeRemote()
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (first, e1) = action("x")
    let (second, e2) = action("y")
    try await sync.enqueue(first, rows: LedgerRows(exercises: [e1]))
    // While the first is on its way the user saves again, and that save asks for a send.
    await remote.setWhileSending {
      try? await sync.enqueue(second, rows: LedgerRows(exercises: [e2]))
      _ = await sync.sync(pull: false)
    }
    #expect(await sync.sync() == .synced)
    #expect(await remote.sent == [first.id, second.id])
    #expect(await sync.current.outbox.isEmpty)
  }

  @Test func aClosedCopyWritesNothingMoreToDisk() async throws {
    let dir = root()
    let store = LedgerStore(root: dir)
    let remote = FakeRemote()
    let sync = LedgerSync(userId: "u", store: store, remote: remote)
    await sync.open()
    let (a, e) = action("x")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))
    // Sign-out: the files are erased and a send that was still running must not bring them back.
    await sync.close()
    try await store.erase(userId: "u")
    _ = await sync.sync()
    #expect(await remote.sent.isEmpty)
    #expect(await store.load(userId: "u").outbox.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("u/ledger.json").path))
  }

  @Test func actionsGoOutOldestFirst() async throws {
    let remote = FakeRemote()
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (first, e1) = action("x")
    let (second, e2) = action("y")
    try await sync.enqueue(first, rows: LedgerRows(exercises: [e1]))
    try await sync.enqueue(second, rows: LedgerRows(exercises: [e2]))
    _ = await sync.sync()
    #expect(await remote.sent == [first.id, second.id])
  }

  @Test func offlineKeepsTheQueueOnTheDevice() async throws {
    let remote = FakeRemote()
    await remote.script(pull: URLError(.notConnectedToInternet), outcomes: [])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))

    #expect(await sync.sync() == .offline)
    #expect(await sync.current.outbox.count == 1)
    #expect(await sync.current.lastPulledAt == nil)
  }

  @Test func losingTheConnectionWhileSendingKeepsTheRest() async throws {
    let remote = FakeRemote()
    await remote.script(outcomes: [.success(.applied(stamps: [:])), .failure(URLError(.networkConnectionLost))])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    for id in ["x", "y", "z"] {
      let (a, e) = action(id)
      try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))
    }
    #expect(await sync.sync() == .offline)
    #expect(await sync.current.outbox.count == 2)
  }

  @Test func queueSurvivesARestartAndSendsLater() async throws {
    let store = LedgerStore(root: root())
    let remote = FakeRemote()
    await remote.script(pull: URLError(.notConnectedToInternet), outcomes: [])
    let first = LedgerSync(userId: "u", store: store, remote: remote)
    await first.open()
    let (a, e) = action("x")
    try await first.enqueue(a, rows: LedgerRows(exercises: [e]))
    _ = await first.sync()

    // Restart: a new engine reads the same folder and sends once the network is back.
    await remote.script(pull: nil, outcomes: [])
    let second = LedgerSync(userId: "u", store: store, remote: remote)
    await second.open()
    #expect(await second.current.outbox.count == 1)
    #expect(await second.current.exercises["x"] != nil)
    #expect(await second.sync() == .synced)
    #expect(await second.current.outbox.isEmpty)
  }

  @Test func aConflictStopsTheQueueUntilTheUserDecides() async throws {
    let remote = FakeRemote()
    await remote.script(outcomes: [.success(.conflict(ids: ["x"]))])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (first, e1) = action("x")
    let (second, e2) = action("y")
    try await sync.enqueue(first, rows: LedgerRows(exercises: [e1]))
    try await sync.enqueue(second, rows: LedgerRows(exercises: [e2]))

    #expect(await sync.sync() == .needsAttention(conflicts: 1))
    // The later action must not go out before the conflicted one is resolved... it waits in the
    // queue, and a later run does not resend the conflicted one.
    #expect(await remote.sent == [first.id])
    #expect(await sync.current.readyActions.map(\.id) == [second.id])
  }

  @Test func keepMineSendsTheConflictedActionAgainAsARestore() async throws {
    let remote = FakeRemote()
    await remote.script(outcomes: [.success(.conflict(ids: ["x"]))])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x", base: when, fields: ["name"])
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))
    _ = await sync.sync()

    try await sync.keepMine(a.id)
    #expect(await sync.sync() == .synced)
    #expect(await sync.current.outbox.isEmpty)
    #expect(await remote.sent == [a.id, a.id])
    #expect(await remote.sentBases.last! == nil)
  }

  @Test func useTheOtherVersionDropsMineAndTheRowGoesAway() async throws {
    let remote = FakeRemote()
    await remote.script(outcomes: [.success(.conflict(ids: ["x"]))])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x", base: when, fields: ["name"])
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))
    _ = await sync.sync()

    try await sync.useServer(a.id)
    #expect(await sync.current.outbox.isEmpty)
    #expect(await sync.current.exercises["x"] == nil)
  }

  @Test func aDuplicateCountsAsSent() async throws {
    let remote = FakeRemote()
    await remote.script(outcomes: [.success(.duplicate)])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))

    #expect(await sync.sync() == .synced)
    #expect(await sync.current.outbox.isEmpty)
  }

  @Test func anotherErrorKeepsTheQueueForTheNextRun() async throws {
    struct ServerError: Error {}
    let remote = FakeRemote()
    await remote.script(outcomes: [.failure(ServerError())])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("x")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))

    if case .failed = await sync.sync() {} else { Issue.record("expected .failed") }
    #expect(await sync.current.outbox.count == 1)
  }

  @Test func aPullBringsServerRowsAndKeepsUnsentOnes() async throws {
    let remote = FakeRemote()
    await remote.setSnapshot(LedgerSnapshot(exercises: [exercise("server")], versions: ["server": when]))
    await remote.script(pull: nil, outcomes: [.failure(URLError(.notConnectedToInternet))])
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()
    let (a, e) = action("mine")
    try await sync.enqueue(a, rows: LedgerRows(exercises: [e]))
    _ = await sync.sync()
    #expect(await sync.current.exercises.keys.sorted() == ["mine", "server"])
  }
}

@Suite struct LedgerSyncStampTests {
  @Test func anEditQueuedAfterACreateUsesTheStampTheServerGave() async throws {
    let serverTime = Date(timeIntervalSince1970: 1_800_000_900)
    let remote = FakeRemote()
    let sync = LedgerSync(userId: "u", store: LedgerStore(root: root()), remote: remote)
    await sync.open()

    // Create, then edit before the create has been sent: the edit's base is the device clock.
    let (create, row) = action("x", name: "Press")
    try await sync.enqueue(create, rows: LedgerRows(exercises: [row]))
    let (edit, edited) = action("x", name: "Bench", base: await sync.current.version(of: "x"), fields: ["name"])
    try await sync.enqueue(edit, rows: LedgerRows(exercises: [edited]))

    // The server applies the create and tells us its own stamp. The edit must now start from it,
    // which only works when the engine reads the second action after the first was applied.
    await remote.script(outcomes: [.success(.applied(stamps: ["x": serverTime])), .success(.applied(stamps: [:]))])
    #expect(await sync.sync() == .synced)
    #expect(await remote.sentBases == [nil, serverTime])
  }
}
