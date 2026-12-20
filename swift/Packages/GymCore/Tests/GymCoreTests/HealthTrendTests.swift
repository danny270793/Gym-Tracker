import Foundation
import GymCore
import Testing

// Wed 11 Mar 2026.
private let now = date(2026, 3, 11, 20)
private let targets = NutritionTargets(bmr: 1700, maintenance: 2500, calories: 2400, proteinGrams: 150)

private func food(_ month: Int, _ day: Int, protein: Double, calories: Double) -> FoodEntry {
  FoodEntry(date: date(2026, month, day, 12), meal: .lunch, proteinGrams: protein, calories: calories, details: "")
}

private func night(_ month: Int, _ day: Int, hours: Double, awakeMinutes: Int? = nil) -> SleepEntry {
  let start = date(2026, month, day, 23)
  return SleepEntry(start: start, end: start.addingTimeInterval(hours * 3600), awakeMinutes: awakeMinutes)
}

private func trend(_ metric: HealthMetric, _ all: [HealthTrend]) -> HealthTrend {
  all.first { $0.metric == metric }!
}

@Test func oneTrendPerMetric() {
  let all = HealthTrendCalculator.trends(period: .week, food: [], sleep: [], targets: nil, now: now)
  #expect(all.map(\.metric) == [.protein, .calories, .sleep])
}

@Test func dailyTotalsAverageMinAndMax() {
  let all = HealthTrendCalculator.trends(
    period: .week,
    food: [
      food(3, 9, protein: 100, calories: 2000),
      food(3, 9, protein: 50, calories: 500),  // same day: summed to 150 g and 2500 kcal
      food(3, 10, protein: 90, calories: 1500),
      food(3, 11, protein: 120, calories: 2000),
    ],
    sleep: [], targets: targets, now: now)
  let protein = trend(.protein, all)
  #expect(protein.points.map(\.value) == [150, 90, 120])
  #expect(protein.average == 120)
  #expect(protein.minimum?.value == 90)
  #expect(protein.minimum?.date == date(2026, 3, 10))
  #expect(protein.maximum?.value == 150)
  #expect(protein.maximum?.date == date(2026, 3, 9))
  let calories = trend(.calories, all)
  #expect(calories.average == 2000)
  #expect(calories.minimum?.value == 1500)
  #expect(calories.maximum?.value == 2500)
}

@Test func daysWithNothingLoggedAreNotZeros() {
  let all = HealthTrendCalculator.trends(
    period: .week, food: [food(3, 5, protein: 100, calories: 2000)], sleep: [], targets: nil, now: now)
  let protein = trend(.protein, all)
  #expect(protein.points.count == 1)
  #expect(protein.minimum?.value == 100)
}

@Test func periodStartsSoManyDaysBackAndIncludesToday() {
  let food = [
    food(3, 4, protein: 10, calories: 100),  // 7 days back: outside a 7-day period
    food(3, 5, protein: 20, calories: 200),  // first day of the period
    food(3, 11, protein: 30, calories: 300),  // today
    food(3, 12, protein: 40, calories: 400),  // tomorrow: outside
  ]
  let week = HealthTrendCalculator.trends(period: .week, food: food, sleep: [], targets: nil, now: now)
  let protein = trend(.protein, week)
  #expect(protein.start == date(2026, 3, 5))
  #expect(protein.end == date(2026, 3, 11))
  #expect(protein.points.map(\.value) == [20, 30])
  let month = HealthTrendCalculator.trends(period: .month, food: food, sleep: [], targets: nil, now: now)
  #expect(trend(.protein, month).points.map(\.value) == [10, 20, 30])
}

@Test func sleepCountsOnTheDayItEndsAndSubtractsTimeAwake() {
  let all = HealthTrendCalculator.trends(
    period: .week,
    food: [],
    sleep: [
      night(3, 8, hours: 8),  // ends Mar 9 at 07:00 -> 8 h
      night(3, 9, hours: 7, awakeMinutes: 60),  // ends Mar 10 -> 6 h asleep
      SleepEntry(start: date(2026, 3, 10, 14), end: date(2026, 3, 10, 14, 30), isNap: true),  // Mar 10 nap, 30 min
    ],
    targets: nil, sleepGoalHours: 7.5, now: now)
  let sleep = trend(.sleep, all)
  #expect(sleep.points.map(\.date) == [date(2026, 3, 9), date(2026, 3, 10)])
  #expect(sleep.points.map(\.value) == [28_800, 23_400])
  #expect(sleep.average == 26_100)
  #expect(sleep.minimum?.value == 23_400)
  #expect(sleep.maximum?.value == 28_800)
  #expect(sleep.target == 27_000)
}

@Test func targetsComeFromTheNutritionTargets() {
  let withGoals = HealthTrendCalculator.trends(period: .week, food: [], sleep: [], targets: targets, now: now)
  #expect(trend(.protein, withGoals).target == 150)
  #expect(trend(.calories, withGoals).target == 2400)
  #expect(trend(.sleep, withGoals).target == 28_800.0)
  let without = HealthTrendCalculator.trends(period: .week, food: [], sleep: [], targets: nil, now: now)
  #expect(trend(.protein, without).target == nil)
  #expect(trend(.calories, without).target == nil)
}

@Test func emptyTrendHasNoFigures() {
  let protein = trend(.protein, HealthTrendCalculator.trends(period: .quarter, food: [], sleep: [], targets: nil, now: now))
  #expect(protein.points.isEmpty)
  #expect(protein.average == nil)
  #expect(protein.minimum == nil)
  #expect(protein.maximum == nil)
}
