import GymCore
import SwiftUI

/// Edits the rest after one set: minutes and seconds on two wheels, or none at all.
struct RestPickerSheet: View {
  let initial: Int?
  /// Called with the chosen seconds, or nil when the rest is cleared.
  let onDone: (Int?) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var minutes: Int
  @State private var seconds: Int

  init(initial: Int?, onDone: @escaping (Int?) -> Void) {
    self.initial = initial
    self.onDone = onDone
    let parts = RestTime.parts(initial)
    _minutes = State(initialValue: parts.minutes)
    _seconds = State(initialValue: parts.seconds)
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Text(RestTime.text(RestTime.seconds(minutes: minutes, seconds: seconds)))
          .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
          .padding(.top, 8)
        HStack(spacing: 0) {
          Picker(L("restMinutes"), selection: $minutes) {
            ForEach(0...(RestTime.maxSeconds / 60), id: \.self) { Text("\($0)").tag($0) }
          }
          Picker(L("restSeconds"), selection: $seconds) {
            ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
          }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        Button(L("restClear"), role: .destructive) {
          onDone(nil)
          dismiss()
        }
        .padding(.bottom, 8)
      }
      .navigationTitle(L("restTitle"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(L("restDone")) {
            onDone(RestTime.seconds(minutes: minutes, seconds: seconds))
            dismiss()
          }
        }
      }
    }
    .presentationDetents([.height(380)])
  }
}
