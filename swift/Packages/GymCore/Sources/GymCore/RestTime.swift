import Foundation

/// Rest between sets, shown as minutes and seconds.
public enum RestTime {
  /// Longest rest the editor offers.
  public static let maxSeconds = 20 * 60

  /// "02:00" for 120. Nil (not recorded) reads as "--:--".
  public static func text(_ seconds: Int?) -> String {
    guard let seconds, seconds >= 0 else { return "--:--" }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }

  /// Minutes and seconds of [seconds], with nil as 0:00 for a picker.
  public static func parts(_ seconds: Int?) -> (minutes: Int, seconds: Int) {
    let value = max(0, min(seconds ?? 0, maxSeconds))
    return (value / 60, value % 60)
  }

  /// Seconds for a picker's minutes and seconds, kept within the allowed range.
  public static func seconds(minutes: Int, seconds: Int) -> Int {
    max(0, min(minutes * 60 + seconds, maxSeconds))
  }
}
