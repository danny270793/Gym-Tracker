import Foundation

extension Workout {
  /// True when [other] holds the same data, ignoring `updatedAt`.
  ///
  /// The session screen stamps `updatedAt` on every edit, so comparing the whole value would
  /// call a workout "changed" even after the user put every field back. This is what decides
  /// whether Save is enabled.
  public func hasSameContent(as other: Workout) -> Bool {
    var same = self
    same.updatedAt = other.updatedAt
    return same == other
  }
}
