import Foundation

/// What a trend chart shows. One chart per metric.
public enum HealthMetric: String, CaseIterable, Sendable, Identifiable {
  case protein, calories, sleep
  public var id: String { rawValue }
}

/// How far back a trend looks, ending today.
public enum TrendPeriod: Int, CaseIterable, Sendable, Identifiable {
  case week = 7
  case month = 30
  case quarter = 90
  public var id: Int { rawValue }
  public var days: Int { rawValue }
}

/// One logged day. Protein in grams, calories in kcal, sleep in seconds asleep.
public struct TrendPoint: Identifiable, Sendable, Equatable {
  public var date: Date
  public var value: Double
  public var id: Date { date }
}

/// The daily values of one metric over a period, with the figures the chart reports.
public struct HealthTrend: Identifiable, Sendable, Equatable {
  public var metric: HealthMetric
  public var start: Date
  public var end: Date
  /// Only days that have data, oldest first. A day with nothing logged is not a zero.
  public var points: [TrendPoint]
  /// The daily requirement (grams, kcal or seconds); nil when none is set.
  public var target: Double?

  public var id: HealthMetric { metric }

  public var average: Double? {
    points.isEmpty ? nil : points.reduce(0) { $0 + $1.value } / Double(points.count)
  }
  public var minimum: TrendPoint? { points.min { $0.value < $1.value } }
  public var maximum: TrendPoint? { points.max { $0.value < $1.value } }
}

public enum HealthTrendCalculator {
  /// One trend per metric for the `period` ending on `now`'s day (included). Like the weekly
  /// screen, days with nothing logged are left out of the average, minimum and maximum.
  public static func trends(
    period: TrendPeriod, food: [FoodEntry], sleep: [SleepEntry], targets: NutritionTargets?,
    sleepGoalHours: Double = HealthWeekCalculator.defaultSleepGoalHours, now: Date = .now,
    calendar: Calendar = .current
  ) -> [HealthTrend] {
    let end = dateOnly(now, calendar: calendar)
    let start = addDays(end, -(period.days - 1), calendar: calendar)
    let range = start...end

    var protein: [Date: Double] = [:]
    var calories: [Date: Double] = [:]
    for entry in food {
      let day = dateOnly(entry.date, calendar: calendar)
      guard range.contains(day) else { continue }
      protein[day, default: 0] += entry.proteinGrams
      calories[day, default: 0] += entry.calories
    }
    var slept: [Date: Double] = [:]
    for entry in sleep {
      let day = dateOnly(entry.end, calendar: calendar)
      guard range.contains(day) else { continue }
      slept[day, default: 0] += entry.asleep
    }

    func trend(_ metric: HealthMetric, _ values: [Date: Double], target: Double?) -> HealthTrend {
      let points = values.filter { $0.value > 0 }.map { TrendPoint(date: $0.key, value: $0.value) }
        .sorted { $0.date < $1.date }
      return HealthTrend(metric: metric, start: start, end: end, points: points, target: target)
    }
    return [
      trend(.protein, protein, target: targets.map { Double($0.proteinGrams) }),
      trend(.calories, calories, target: targets.map { Double($0.calories) }),
      trend(.sleep, slept, target: sleepGoalHours * 3600),
    ]
  }
}
