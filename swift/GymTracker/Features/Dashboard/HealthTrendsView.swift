import Charts
import GymCore
import SwiftUI

/// Protein, calories and sleep over time: one chart per metric, each with the daily line and the
/// average, minimum and maximum of the selected period.
struct HealthTrendsView: View {
  @Environment(AppModel.self) private var model
  @Environment(NutritionStore.self) private var nutrition
  @Environment(SleepStore.self) private var sleep
  @Environment(Preferences.self) private var prefs
  @State private var period: TrendPeriod = .month

  private var trends: [HealthTrend] {
    HealthTrendCalculator.trends(
      period: period, food: nutrition.entries, sleep: sleep.entries, targets: nutrition.targets,
      sleepGoalHours: prefs.sleepGoalHours)
  }

  var body: some View {
    let trends = trends
    List {
      Section {
        Picker(L("trendPeriod"), selection: $period) {
          ForEach(TrendPeriod.allCases) { Text(label($0)).tag($0) }
        }
        .pickerStyle(.segmented)
      }
      ForEach(trends) { trend in
        Section {
          TrendChartCard(trend: trend, period: period)
        }
      }
    }
    .navigationTitle(L("trendsTitle"))
    .navigationBarTitleDisplayMode(.inline)
    .task(id: model.dataVersion) {
      await nutrition.load(model: model)
      await sleep.load(model: model)
    }
    .refreshable {
      await model.refresh()
      await nutrition.load(model: model)
      await sleep.load(model: model)
    }
  }

  private func label(_ period: TrendPeriod) -> String {
    switch period {
    case .week: L("trendPeriod7")
    case .month: L("trendPeriod30")
    case .quarter: L("trendPeriod90")
    }
  }
}

private struct TrendChartCard: View {
  let trend: HealthTrend
  let period: TrendPeriod

  private var title: String {
    switch trend.metric {
    case .protein: L("protein")
    case .calories: L("calories")
    case .sleep: L("sleepShort")
    }
  }

  private var tint: Color {
    switch trend.metric {
    case .protein: .blue
    case .calories: .orange
    case .sleep: .indigo
    }
  }

  /// Sleep is drawn in hours; the other metrics keep their own unit.
  private var axisScale: Double { trend.metric == .sleep ? 3600 : 1 }

  private func text(_ value: Double) -> String {
    switch trend.metric {
    case .protein: "\(Int(value.rounded())) \(L("unitGrams"))"
    case .calories: "\(Int(value.rounded())) \(L("unitKcal"))"
    case .sleep: duration(value)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        Text(title).font(.headline)
        Spacer()
        Text(L("trendDaysLogged", "\(trend.points.count)", "\(period.days)"))
          .font(.caption).foregroundStyle(.secondary)
      }
      if trend.points.isEmpty {
        Text(L("trendNoData")).font(.subheadline).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: 120)
      } else {
        chart
        HStack(alignment: .top) {
          stat(L("trendAverage"), trend.average.map(text), date: nil)
          stat(L("trendMinimum"), trend.minimum.map { text($0.value) }, date: trend.minimum?.date)
          stat(L("trendMaximum"), trend.maximum.map { text($0.value) }, date: trend.maximum?.date)
        }
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }

  private var chart: some View {
    Chart {
      if let target = trend.target {
        RuleMark(y: .value(L("goal"), target / axisScale))
          .foregroundStyle(.green.opacity(0.6))
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
      }
      if let average = trend.average {
        RuleMark(y: .value(L("trendAverage"), average / axisScale))
          .foregroundStyle(tint.opacity(0.7))
          .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
      }
      ForEach(trend.points) { point in
        LineMark(x: .value("Date", point.date, unit: .day), y: .value(title, point.value / axisScale))
          .foregroundStyle(tint)
          .interpolationMethod(.monotone)
        PointMark(x: .value("Date", point.date, unit: .day), y: .value(title, point.value / axisScale))
          .foregroundStyle(tint)
          .symbolSize(period == .quarter ? 14 : 30)
      }
      if let low = trend.minimum {
        PointMark(x: .value("Date", low.date, unit: .day), y: .value(title, low.value / axisScale))
          .foregroundStyle(.red).symbolSize(70)
      }
      if let high = trend.maximum {
        PointMark(x: .value("Date", high.date, unit: .day), y: .value(title, high.value / axisScale))
          .foregroundStyle(.green).symbolSize(70)
      }
    }
    .chartXScale(domain: trend.start...trend.end)
    .chartYScale(domain: .automatic(includesZero: false))
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { _ in
        AxisGridLine()
        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
      }
    }
    .frame(height: 180)
    .accessibilityLabel(title)
  }

  private func stat(_ label: String, _ value: String?, date: Date?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value ?? "–").font(.subheadline.weight(.semibold)).monospacedDigit()
      Text(date.map(formatShortDate) ?? " ").font(.caption2).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
