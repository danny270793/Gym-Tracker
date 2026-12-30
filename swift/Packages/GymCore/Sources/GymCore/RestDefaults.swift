import Foundation

/// The rest a new set gets: `between` after each set (2 minutes unless the user changes the
/// setting), and 3 minutes after the last set of an exercise. They are only starting values;
/// every rest can be edited.
public enum RestDefaults {
  /// Starting value for the setting "Default rest between sets".
  public static let between = 120
  public static let afterLast = 180

  /// [sets] with the default rest on each: `between` after every set and `afterLast` after the last.
  /// Used for the sets of a new workout.
  public static func applied(to sets: [WorkoutSet], between: Int = RestDefaults.between) -> [WorkoutSet] {
    sets.enumerated().map { index, set in
      var copy = set
      copy.restSeconds = index == sets.count - 1 ? afterLast : between
      return copy
    }
  }

  /// Adds [new] at the end. It becomes the last set, so it gets `afterLast`; the set that was
  /// last goes back to `between`, unless the user had already changed its rest.
  public static func appending(_ new: WorkoutSet, to sets: [WorkoutSet], between: Int = RestDefaults.between) -> [WorkoutSet] {
    var result = sets
    if let last = result.indices.last, result[last].restSeconds == afterLast {
      result[last].restSeconds = between
    }
    var added = new
    added.restSeconds = afterLast
    result.append(added)
    return result
  }

  /// Removes the set at [index]. When it was the last one, the new last set takes `afterLast`
  /// if it still has the default `between`.
  public static func removing(at index: Int, from sets: [WorkoutSet], between: Int = RestDefaults.between) -> [WorkoutSet] {
    guard sets.indices.contains(index) else { return sets }
    var result = sets
    result.remove(at: index)
    if index == sets.count - 1, let last = result.indices.last, result[last].restSeconds == between {
      result[last].restSeconds = afterLast
    }
    return result
  }
}
