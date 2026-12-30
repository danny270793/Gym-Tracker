import GymCore
import LocalAuthentication
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
  case system, en, es
  var id: String { rawValue }
  var code: String? { self == .system ? nil : rawValue }
  var label: String {
    switch self {
    case .system: L("settingsLanguageSystem")
    case .en: L("settingsLanguageEnglish")
    case .es: L("settingsLanguageSpanish")
    }
  }
}

enum AppTheme: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: String { rawValue }
  var colorScheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
  var label: String {
    switch self {
    case .system: L("settingsThemeSystem")
    case .light: L("settingsThemeLight")
    case .dark: L("settingsThemeDark")
    }
  }
}

@MainActor @Observable
final class Preferences {
  private let defaults = UserDefaults.standard

  var language: AppLanguage {
    didSet {
      defaults.set(language.rawValue, forKey: "app_language_preference")
      L10n.apply(language)
    }
  }

  var theme: AppTheme {
    didSet { defaults.set(theme.rawValue, forKey: "app_theme_preference") }
  }

  var biometricUnlock: Bool {
    didSet { defaults.set(biometricUnlock, forKey: "app_biometric_unlock_enabled") }
  }

  /// Display preference only. Loads are stored in pounds.
  var weightUnit: WeightUnit {
    didSet { defaults.set(weightUnit.rawValue, forKey: "app_weight_unit") }
  }

  /// Rest after each set in a new workout, in seconds. Device-only.
  var defaultRestBetween: Int {
    didSet { defaults.set(defaultRestBetween, forKey: "app_default_rest_between") }
  }

  /// Hours of sleep that count as "reached" in the weekly health view. Device-only.
  var sleepGoalHours: Double {
    didSet { defaults.set(sleepGoalHours, forKey: "app_sleep_goal_hours") }
  }

  init() {
    let savedSleepGoal = UserDefaults.standard.double(forKey: "app_sleep_goal_hours")
    sleepGoalHours = savedSleepGoal > 0 ? savedSleepGoal : HealthWeekCalculator.defaultSleepGoalHours
    language = AppLanguage(rawValue: defaults.string(forKey: "app_language_preference") ?? "") ?? .system
    theme = AppTheme(rawValue: defaults.string(forKey: "app_theme_preference") ?? "") ?? .system
    biometricUnlock = defaults.bool(forKey: "app_biometric_unlock_enabled")
    weightUnit = WeightUnit(rawValue: defaults.string(forKey: "app_weight_unit") ?? "") ?? .lb
    let savedRest = defaults.integer(forKey: "app_default_rest_between")
    defaultRestBetween = savedRest > 0 ? savedRest : RestDefaults.between
    L10n.apply(language)
  }

  var biometricAvailable: Bool {
    LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
  }

  func authenticate(reason: String) async -> Bool {
    let context = LAContext()
    return (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
  }
}
