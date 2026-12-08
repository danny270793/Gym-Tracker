import Foundation
import GymCore

/// The device copy for one signed-in user. It starts once, sends what is waiting, and puts
/// the copy in front of the repository the first time a download has filled it (until then
/// the screens keep reading the server, so the first launch never shows an empty app).
public actor DeviceLedger {
  private let remote: LedgerRemote
  private let queue: LedgerQueue
  private let store: LedgerStore
  private let currentUser: @Sendable () -> String?
  private var sync: LedgerSync?
  private var userId: String?
  private var attached = false

  public init(repo: GymRepository) {
    self.init(remote: repo, queue: repo.ledgerQueue, store: .shared, currentUser: { [repo] in repo.userId })
  }

  init(remote: LedgerRemote, queue: LedgerQueue, store: LedgerStore, currentUser: @escaping @Sendable () -> String?) {
    self.remote = remote
    self.queue = queue
    self.store = store
    self.currentUser = currentUser
  }

  /// The user this copy belongs to, nil before `start`.
  public var owner: String? { userId }

  /// Opens the copy for the signed-in user. Calling it again does nothing. It only reads the disk:
  /// it never waits for the network, so a copy downloaded before is in use as soon as it returns.
  public func start() async {
    guard sync == nil, let uid = currentUser() else { return }
    let s = LedgerSync(userId: uid, store: store, remote: remote)
    await s.open()
    sync = s
    userId = uid
    // A copy that was downloaded in an earlier run is already full: use it from the start, so a
    // launch without connection shows the data at once instead of waiting for a download to fail.
    if await s.current.lastPulledAt != nil {
      await queue.attach(s)
      attached = true
    }
  }

  /// Sends what is waiting and brings the server's changes in.
  @discardableResult
  public func syncNow() async -> SyncResult? {
    await start()
    guard let sync else { return nil }
    let result = await sync.sync()
    if !attached, await sync.current.lastPulledAt != nil {
      await queue.attach(sync)
      attached = true
    }
    return result
  }

  /// Whether screens already read from the copy (the first download has finished).
  public var isAttached: Bool { attached }

  /// What the device holds right now, or nil before `start`.
  public func snapshot() async -> LocalLedger? { await sync?.current }

  /// "Keep mine" on a conflicted change.
  public func keepMine(_ id: UUID) async { try? await sync?.keepMine(id) }

  /// "Use the other version" on a conflicted change.
  public func useServer(_ id: UUID) async { try? await sync?.useServer(id) }

  /// Called after a background send, to refresh what the app counts.
  public func onChange(_ handler: (@Sendable () async -> Void)?) async {
    await queue.observe(handler)
  }

  /// The session ended without the user signing out: stops using the copy but keeps its files,
  /// so changes not yet sent are still there if the same user signs in again.
  public func detach() async {
    await queue.attach(nil)
    await queue.observe(nil)
    sync = nil
    userId = nil
    attached = false
  }

  /// Sign-out: detaches the copy and erases this user's files, unsent changes included.
  public func stop() async {
    let uid = userId
    await sync?.close()
    await detach()
    if let uid { try? await LedgerStore.shared.erase(userId: uid) }
  }
}
