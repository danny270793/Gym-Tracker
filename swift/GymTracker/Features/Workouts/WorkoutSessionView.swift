import GymCore
import SwiftUI

private struct ExerciseRoute: Hashable, Identifiable { let id: String }

/// The set whose rest is being edited.
private struct RestTarget: Identifiable {
  let rowId: String
  let index: Int
  var id: String { "\(rowId)#\(index)" }
}

struct WorkoutSessionView: View {
  @Environment(AppModel.self) private var model
  @Environment(Preferences.self) private var prefs
  @Environment(\.dismiss) private var dismiss
  let workoutId: String

  @State private var workout: Workout?
  /// The workout as it was last saved (or loaded). Save is enabled only when `workout` differs from it.
  @State private var saved: Workout?
  @State private var saving = false
  @State private var detail: ExerciseRoute?
  @State private var restTarget: RestTarget?
  @State private var showAdd = false
  @State private var showFinish = false
  @State private var showRename = false
  @State private var titleDraft = ""
  @State private var removed: (index: Int, row: WorkoutExercise)?

  /// True when something differs from what is saved. Putting every value back turns it off again.
  private var dirty: Bool {
    guard let workout, let saved else { return false }
    return !workout.hasSameContent(as: saved)
  }

  var body: some View {
    Group {
      if let workout {
        session(workout)
      } else {
        ContentUnavailableView(L("loadError"), systemImage: "questionmark")
      }
    }
    .navigationTitle(workout?.title ?? "")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) {
        Button(workout?.title ?? "") { beginRename() }.font(.headline).lineLimit(1)
      }
      ToolbarItem(placement: .primaryAction) {
        if saving {
          ProgressView()
        } else {
          Button(L("save")) { Task { await save() } }
            .disabled(!dirty)
        }
      }
      ToolbarItem(placement: .primaryAction) {
        Menu {
          if workout?.isFinished == true {
            Button(L("reopenWorkout")) { reopen() }
          } else {
            Button(L("finishWorkout")) { showFinish = true }
          }
          Button(L("delete"), role: .destructive) { Task { await deleteWorkout() } }
        } label: {
          Image(systemName: "ellipsis.circle")
        }
        .disabled(saving)
      }
    }
    .sheet(isPresented: $showAdd) {
      ExercisePicker { id in addExercise(id) }
    }
    .sheet(item: $restTarget) { target in
      RestPickerSheet(initial: restSeconds(target)) { seconds in
        guard let row = workout?.exercises.first(where: { $0.id == target.rowId }) else { return }
        updateSet(row, target.index) { $0.restSeconds = seconds }
      }
    }
    .alert(L("workoutTitleLabel"), isPresented: $showRename) {
      TextField(L("workoutTitleLabel"), text: $titleDraft)
      Button(L("save")) { applyTitle() }
      Button(L("cancel"), role: .cancel) {}
    }
    .confirmationDialog(L("finishWorkoutTitle"), isPresented: $showFinish, titleVisibility: .visible) {
      finishActions
    }
    .navigationDestination(item: $detail) { ExerciseDetailView(exerciseId: $0.id) }
    // While saving, a loader covers the screen and blocks taps, so nothing is edited mid-upload.
    .overlay {
      if saving {
        ZStack {
          Color.black.opacity(0.08).ignoresSafeArea()
          ProgressView().controlSize(.large)
        }
      }
    }
    .onAppear { loadWorkout() }
  }

  /// Prefers the on-device draft, which holds edits that were never saved to Supabase.
  private func loadWorkout() {
    guard workout == nil else { return }
    let stored = model.workout(workoutId)
    saved = stored
    if let draft = WorkoutDraftStore.load(workoutId) {
      // A draft identical to what is saved is not an edit: drop it so Save stays off.
      if let stored, draft.hasSameContent(as: stored) {
        WorkoutDraftStore.clear(workoutId)
        workout = stored
      } else {
        workout = draft
      }
    } else {
      workout = stored
    }
  }

  @ViewBuilder
  private var finishActions: some View {
    Button(L("finish")) { finish() }
    Button(L("cancel"), role: .cancel) {}
  }

  private func session(_ workout: Workout) -> some View {
    List {
      Section {
        DatePicker(L("changeDate"), selection: dateBinding, displayedComponents: .date)
        if workout.isFinished {
          Text(L("finished")).foregroundStyle(.secondary)
        }
      }
      // Press and hold an exercise and drag it to another spot to reorder.
      ForEach(workout.exercises) { row in
        exerciseSection(row)
      }
      .onMove { moveExercises(from: $0, to: $1) }
      Section {
        Button(L("addExercise"), systemImage: "plus") { showAdd = true }
      }
      if let removed {
        Section {
          Button(L("undo")) { undo(removed) }
            .buttonStyle(.bordered)
        } header: {
          Text(L("exerciseRemoved"))
        }
      }
    }
  }

  private func exerciseSection(_ row: WorkoutExercise) -> some View {
    let exercise = model.exercise(row.exerciseId)
    let load = LoadText(type: exercise?.loadType ?? .weight, unit: prefs.weightUnit)
    return Section {
      if !row.sets.isEmpty {
        ColumnLabels(leading: [L("reps")], discs: load.isDiscs, reservesRemoveButton: true)
      }
      ForEach(Array(row.sets.enumerated()), id: \.offset) { setIndex, set in
        Group {
          setRow(row: row, index: setIndex, set: set, discs: load.isDiscs)
          restRow(row: row, index: setIndex, set: set)
        }
      }
      Button(L("addSet"), systemImage: "plus") { addSet(row) }
    } header: {
      HStack {
        Text(exercise?.name ?? L("deletedExercise"))
        Spacer()
        Button(L("seeMore")) { detail = ExerciseRoute(id: row.exerciseId) }
          .font(.footnote)
          .textCase(nil)
        Menu {
          Button(L("removeExercise"), systemImage: "trash", role: .destructive) { remove(row) }
        } label: {
          Image(systemName: "ellipsis").frame(width: 32, height: 32)
        }
        .textCase(nil)
      }
    }
  }

  private func setRow(row: WorkoutExercise, index: Int, set: WorkoutSet, discs: Bool) -> some View {
    HStack(spacing: 10) {
      IntField(placeholder: L("reps"), value: setBinding(row, index, \.reps))
      LoadEditor(pounds: setBinding(row, index, \.load), discs: discs, unit: prefs.weightUnit)
      Button(role: .destructive) {
        removeSet(row, index)
      } label: {
        Image(systemName: "minus.circle")
      }
      .buttonStyle(.plain)
    }
  }

  /// The rest after a set, between it and the next one. Tapping it edits the time.
  private func restRow(row: WorkoutExercise, index: Int, set: WorkoutSet) -> some View {
    Button {
      restTarget = RestTarget(rowId: row.id, index: index)
    } label: {
      HStack(spacing: 6) {
        Spacer()
        Image(systemName: "timer")
        Text(RestTime.text(set.restSeconds)).monospacedDigit()
        Spacer()
      }
      .font(.footnote)
      .foregroundStyle(set.restSeconds == nil ? .tertiary : .secondary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(L("restTitle"))
    .accessibilityValue(RestTime.text(set.restSeconds))
  }

  private func restSeconds(_ target: RestTarget) -> Int? {
    workout?.exercises.first { $0.id == target.rowId }?.sets[safe: target.index]?.restSeconds
  }

  private func setBinding(_ row: WorkoutExercise, _ index: Int, _ keyPath: WritableKeyPath<WorkoutSet, Int>) -> Binding<Int> {
    Binding(
      get: { workout?.exercises.first { $0.id == row.id }?.sets[safe: index]?[keyPath: keyPath] ?? 0 },
      set: { newValue in updateSet(row, index) { $0[keyPath: keyPath] = newValue } }
    )
  }

  private func setBinding(_ row: WorkoutExercise, _ index: Int, _ keyPath: WritableKeyPath<WorkoutSet, Double>) -> Binding<Double> {
    Binding(
      get: { workout?.exercises.first { $0.id == row.id }?.sets[safe: index]?[keyPath: keyPath] ?? 0 },
      set: { newValue in updateSet(row, index) { $0[keyPath: keyPath] = newValue } }
    )
  }

  private func mutate(_ body: (inout Workout) -> Void) {
    guard var current = workout else { return }
    body(&current)
    current.updatedAt = .now
    workout = current
    WorkoutDraftStore.save(current)
  }

  private func updateSet(_ row: WorkoutExercise, _ index: Int, _ body: (inout WorkoutSet) -> Void) {
    mutate { workout in
      guard let entry = workout.exercises.firstIndex(where: { $0.id == row.id }),
        workout.exercises[entry].sets.indices.contains(index)
      else { return }
      body(&workout.exercises[entry].sets[index])
    }
  }

  private func addSet(_ row: WorkoutExercise) {
    mutate { workout in
      guard let entry = workout.exercises.firstIndex(where: { $0.id == row.id }) else { return }
      let previous = workout.exercises[entry].sets.last ?? WorkoutSet(reps: 8)
      workout.exercises[entry].sets = RestDefaults.appending(
        WorkoutSet(reps: previous.reps, load: previous.load), to: workout.exercises[entry].sets,
        between: prefs.defaultRestBetween)
    }
  }

  private func removeSet(_ row: WorkoutExercise, _ index: Int) {
    mutate { workout in
      guard let entry = workout.exercises.firstIndex(where: { $0.id == row.id }) else { return }
      guard workout.exercises[entry].sets.indices.contains(index) else { return }
      workout.exercises[entry].sets = RestDefaults.removing(
        at: index, from: workout.exercises[entry].sets, between: prefs.defaultRestBetween)
    }
  }

  private func moveExercises(from source: IndexSet, to destination: Int) {
    mutate { workout in
      workout.exercises.move(fromOffsets: source, toOffset: destination)
    }
  }

  private func remove(_ row: WorkoutExercise) {
    mutate { workout in
      guard let index = workout.exercises.firstIndex(where: { $0.id == row.id }) else { return }
      removed = (index, workout.exercises.remove(at: index))
    }
  }

  private func undo(_ item: (index: Int, row: WorkoutExercise)) {
    mutate { workout in
      let index = min(item.index, workout.exercises.count)
      workout.exercises.insert(item.row, at: index)
    }
    removed = nil
  }

  private var dateBinding: Binding<Date> {
    Binding(
      get: { workout?.date ?? .now },
      set: { newDate in
        mutate { current in
          let calendar = Calendar.current
          let time = calendar.dateComponents([.hour, .minute], from: current.date)
          var parts = calendar.dateComponents([.year, .month, .day], from: newDate)
          parts.hour = time.hour
          parts.minute = time.minute
          current.date = calendar.date(from: parts) ?? newDate
        }
      }
    )
  }

  private func addExercise(_ id: String) {
    let row = BuildWorkout(between: prefs.defaultRestBetween).adHocEntry(id, model.workouts.filter { $0.id != workoutId })
    mutate { $0.exercises.append(row) }
  }

  private func beginRename() {
    titleDraft = workout?.title ?? ""
    showRename = true
  }

  private func applyTitle() {
    let title = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }
    mutate { $0.title = title }
  }

  private func finish() {
    mutate { workout in
      workout.finishedAt = .now
    }
    Task { await save(closeAfter: true) }
  }

  private func reopen() {
    mutate { $0.finishedAt = nil }
  }

  private func deleteWorkout() async {
    if await model.deleteWorkout(id: workoutId) {
      WorkoutDraftStore.clear(workoutId)
      dismiss()
    }
  }

  /// The only place a session reaches Supabase. The local draft is cleared once the upload succeeds.
  /// Saving keeps the screen open; only finishing the workout closes it.
  private func save(closeAfter: Bool = false) async {
    guard let workout, !saving else { return }
    saving = true
    defer { saving = false }
    guard await model.saveWorkout(workout) else { return }
    await model.raisePlanLoads(from: workout)
    WorkoutDraftStore.clear(workoutId)
    saved = workout
    if closeAfter { dismiss() }
  }
}

private extension Array {
  subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
