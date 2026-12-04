import Foundation

/// Holds the device ledger for the repository. Empty until the app attaches one
/// after sign-in; while it is empty the repository keeps its direct path.
public actor LedgerQueue {
  private var sync: LedgerSync?
  private var observer: (@Sendable () async -> Void)?

  public init() {}

  public func attach(_ sync: LedgerSync?) { self.sync = sync }

  public func current() -> LedgerSync? { sync }

  /// Called after a send that ran in the background, so the app can refresh what it counts
  /// ("3 to send"). Writes never wait for the network: they return once the change is on disk.
  public func observe(_ observer: (@Sendable () async -> Void)?) { self.observer = observer }

  func notify() async { await observer?() }
}
