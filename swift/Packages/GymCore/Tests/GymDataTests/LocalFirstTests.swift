import Foundation
import GymCore
import Testing

@testable import GymData

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func root() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("gym-localfirst-\(UUID().uuidString)", isDirectory: true)
}

private func exercise(_ id: String) -> Exercise {
  Exercise(id: id, name: "Press", createdAt: when, updatedAt: when)
}

/// A server that never answers: every call waits until the task is cancelled.
private struct SilentRemote: LedgerRemote {
  func pullLedger() async throws -> LedgerSnapshot {
    try await Task.sleep(for: .seconds(600))
    return LedgerSnapshot()
  }

  func apply(_ action: LedgerAction) async throws -> ApplyOutcome {
    try await Task.sleep(for: .seconds(600))
    return .duplicate
  }
}

private func seconds(_ body: () async throws -> Void) async rethrows -> Double {
  let start = ContinuousClock.now
  try await body()
  return Double((ContinuousClock.now - start).components.seconds)
    + Double((ContinuousClock.now - start).components.attoseconds) / 1e18
}

/// Saves a device copy as if an earlier run had downloaded it.
private func downloadedCopy(store: LedgerStore, user: String) async throws {
  var ledger = LocalLedger(userId: user)
  ledger.merge(LedgerSnapshot(exercises: [exercise("x")]), now: when)
  try await store.save(ledger)
}

@Suite struct LocalFirstTests {
  @Test func aCopyDownloadedBeforeIsInUseAtStartWhileTheServerNeverAnswers() async throws {
    let store = LedgerStore(root: root())
    try await downloadedCopy(store: store, user: "u")
    let queue = LedgerQueue()
    let device = DeviceLedger(remote: SilentRemote(), queue: queue, store: store, currentUser: { "u" })

    let elapsed = await seconds { await device.start() }

    #expect(elapsed < 1)
    #expect(await device.isAttached)
    let sync = try #require(await queue.current())
    #expect(LedgerReads.exercises(await sync.current).map(\.id) == ["x"])
  }

  @Test func aFirstLaunchWithNothingSavedIsNotAttachedYet() async {
    let queue = LedgerQueue()
    let device = DeviceLedger(remote: SilentRemote(), queue: queue, store: LedgerStore(root: root()), currentUser: { "u" })
    await device.start()
    #expect(await !device.isAttached)
    #expect(await queue.current() == nil)
  }

  @Test func aWriteReturnsAtOnceWhileADownloadIsStuck() async throws {
    let store = LedgerStore(root: root())
    try await downloadedCopy(store: store, user: "u")
    let queue = LedgerQueue()
    let device = DeviceLedger(remote: SilentRemote(), queue: queue, store: store, currentUser: { "u" })
    await device.start()
    let stuck = Task { await device.syncNow() }
    try await Task.sleep(for: .milliseconds(100))

    let sync = try #require(await queue.current())
    let item = LedgerItem(
      entity: .exercise, op: .upsert, id: "y", base: nil, row: LedgerItem.exerciseRow(exercise("y")), fields: nil, name: "Press")
    let elapsed = try await seconds {
      try await sync.enqueue(LedgerAction(label: "save exercise", items: [item]), rows: LedgerRows(exercises: [exercise("y")]))
    }

    #expect(elapsed < 1)
    #expect(LedgerReads.exercises(await sync.current).map(\.id).sorted() == ["x", "y"])
    #expect(await sync.current.pendingCount == 1)
    stuck.cancel()
  }

  @Test func listsSavedByAnEarlierVersionAreServedWithoutTheServer() async throws {
    let cache = OfflineCache(root: root())
    let repo = GymRepository(
      config: GymConfig(url: URL(string: "http://10.255.255.1")!, anonKey: "k"), cache: cache)
    #expect(await repo.savedFirst([Exercise].self, user: "u", name: OfflineCache.exercises) == nil)
    await cache.write([exercise("x")], user: "u", name: OfflineCache.exercises)

    var served: Served<[Exercise]>?
    let elapsed = await seconds { served = await repo.savedFirst([Exercise].self, user: "u", name: OfflineCache.exercises) }

    #expect(elapsed < 1)
    #expect(served?.value.map(\.id) == ["x"])
    #expect(served?.fromCache == true)
  }
}
