import Foundation
import GymCore

/// What the server answers for one action.
public enum ApplyOutcome: Equatable, Sendable {
  /// Written now. [stamps] is the `updatedAt` the server gave each row it wrote (row id to time).
  case applied(stamps: [String: Date])
  /// Written before (same action id): nothing to do.
  case duplicate
  /// Refused because these rows were deleted on the server. Nothing was written.
  case conflict(ids: [String])
}

/// The server side of the sync. `GymRepository` implements it over Supabase;
/// tests use a fake.
public protocol LedgerRemote: Sendable {
  /// Every live row of the signed-in user.
  func pullLedger() async throws -> LedgerSnapshot
  /// Sends one action (`gym_apply_action`).
  func apply(_ action: LedgerAction) async throws -> ApplyOutcome
}

/// How a sync run ended.
public enum SyncResult: Equatable, Sendable {
  /// Everything queued was sent.
  case synced
  /// No connection: the queue stays on the device.
  case offline
  /// Stopped at a conflict: the user has to decide before later actions go out.
  case needsAttention(conflicts: Int)
  /// Something else went wrong; the queue stays and the next run retries.
  case failed(String)
}

/// Keeps `LocalLedger` and the server in step: pull, then send the queue in order.
/// Every change is saved to disk before the next step, so a crash loses nothing.
public actor LedgerSync {
  private let store: LedgerStore
  private let remote: LedgerRemote
  private let userId: String
  private var ledger: LocalLedger
  private var running = false
  /// A change was queued while a run was in progress: the run goes once more before it ends.
  private var closed = false
  private var rerun = false
  /// ...and that one wanted a download too.
  private var rerunPull = false

  public init(userId: String, store: LedgerStore, remote: LedgerRemote) {
    self.userId = userId
    self.store = store
    self.remote = remote
    self.ledger = LocalLedger(userId: userId)
  }

  /// Loads what is on disk. Call once at start-up, before any read or sync.
  public func open() async {
    ledger = await store.load(userId: userId)
  }

  /// Sign-out: nothing is written to disk or sent from now on, so a send still running cannot
  /// bring back the files the sign-out erases.
  public func close() { closed = true }

  private func persist() async throws {
    if !closed { try await store.save(ledger) }
  }

  /// What the screens show.
  public var current: LocalLedger { ledger }

  /// Queues [action] and shows [rows] at once. Returns after the disk write.
  public func enqueue(_ action: LedgerAction, rows: LedgerRows = LedgerRows()) async throws {
    ledger.enqueue(action, rows: rows)
    try await store.save(ledger)
  }

  /// "Keep mine" on a conflicted action.
  public func keepMine(_ actionId: UUID) async throws {
    ledger.keepMine(actionId)
    try await store.save(ledger)
  }

  /// "Use the other version" on a conflicted action: keeps the server's state and drops mine.
  public func useServer(_ actionId: UUID) async throws {
    ledger.useServer(actionId)
    try await store.save(ledger)
  }

  /// Pulls the server copy (unless [pull] is false), then sends the queue oldest first. A second
  /// call while one is running returns `.synced` at once instead of running twice, and makes the
  /// running one go over the queue again before it ends, so a change queued meanwhile is not left behind.
  ///
  /// After a local change the app sends with `pull: false`: it only has something to send, and
  /// downloading every row again for each tap would be wasteful. The copy still reaches the server
  /// copy at the next full sync (start, reconnect, pull to refresh).
  public func sync(pull: Bool = true) async -> SyncResult {
    if running {
      rerun = true
      rerunPull = rerunPull || pull
      return .synced
    }
    running = true
    defer { running = false }
    var result = await run(pull: pull)
    while rerun {
      let again = rerunPull
      rerun = false
      rerunPull = false
      guard result == .synced else { break }
      result = await run(pull: again)
    }
    rerun = false
    rerunPull = false
    return result
  }

  private func run(pull: Bool) async -> SyncResult {
    if closed { return .synced }
    if pull {
      do {
        let server = try await remote.pullLedger()
        ledger.merge(server)
        try await persist()
      } catch {
        return Self.result(for: error)
      }
    }

    // Read each action from the queue right before sending it: an earlier action that was
    // just applied may have re-based this one on the server's stamp.
    for id in ledger.readyActions.map(\.id) {
      if closed { return .synced }
      guard let action = ledger.outbox.first(where: { $0.id == id }), action.status == .pending else { continue }
      do {
        switch try await remote.apply(action) {
        case .applied(let stamps):
          ledger.markApplied(action.id, stamps: stamps)
        case .duplicate:
          ledger.markApplied(action.id)
        case .conflict(let ids):
          ledger.markConflict(action.id, ids: ids)
          try await persist()
          return .needsAttention(conflicts: ledger.conflictCount)
        }
        try await persist()
      } catch {
        return Self.result(for: error)
      }
    }
    return ledger.conflictCount > 0 ? .needsAttention(conflicts: ledger.conflictCount) : .synced
  }

  private static func result(for error: Error) -> SyncResult {
    if let e = error as? URLError, e.code != .cancelled { return .offline }
    if isOfflineError(error) { return .offline }
    return .failed(error.localizedDescription)
  }
}
