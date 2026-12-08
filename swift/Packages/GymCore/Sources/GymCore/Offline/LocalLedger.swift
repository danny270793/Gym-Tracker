import Foundation

/// What the server has, as one download. `versions` holds each row's server `updatedAt`.
public struct LedgerSnapshot: Sendable, Equatable {
  public var exercises: [Exercise]
  public var routines: [Routine]
  public var plan: WeeklyPlan
  public var workouts: [Workout]
  public var foods: [FoodEntry]
  public var sleeps: [SleepEntry]
  public var profile: NutritionProfile?
  public var versions: [String: Date]

  public init(
    exercises: [Exercise] = [], routines: [Routine] = [], plan: WeeklyPlan = WeeklyPlan(),
    workouts: [Workout] = [], foods: [FoodEntry] = [], sleeps: [SleepEntry] = [],
    profile: NutritionProfile? = nil, versions: [String: Date] = [:]
  ) {
    self.exercises = exercises
    self.routines = routines
    self.plan = plan
    self.workouts = workouts
    self.foods = foods
    self.sleeps = sleeps
    self.profile = profile
    self.versions = versions
  }
}

/// The rows a user action shows on the screens while it waits to be sent.
public struct LedgerRows: Sendable {
  public var exercises: [Exercise] = []
  public var routines: [Routine] = []
  public var workouts: [Workout] = []
  public var foods: [FoodEntry] = []
  public var sleeps: [SleepEntry] = []
  public var profile: NutritionProfile?

  public init(
    exercises: [Exercise] = [], routines: [Routine] = [], workouts: [Workout] = [],
    foods: [FoodEntry] = [], sleeps: [SleepEntry] = [], profile: NutritionProfile? = nil
  ) {
    self.exercises = exercises
    self.routines = routines
    self.workouts = workouts
    self.foods = foods
    self.sleeps = sleeps
    self.profile = profile
  }
}

/// The data as the device sees it: the rows it knows plus the actions not yet sent.
/// Screens read this, so they show a change the moment it is made, online or not.
/// Pure value type: no network, no disk.
public struct LocalLedger: Codable, Sendable, Equatable {
  public var userId: String?
  /// When the server's copy was last downloaded. Nil until the first successful pull:
  /// until then the device copy is empty and must not stand in for the server.
  public private(set) var lastPulledAt: Date?
  public private(set) var exercises: [String: Exercise] = [:]
  public private(set) var routines: [String: Routine] = [:]
  public private(set) var plan = WeeklyPlan()
  public private(set) var workouts: [String: Workout] = [:]
  public private(set) var foods: [String: FoodEntry] = [:]
  public private(set) var sleeps: [String: SleepEntry] = [:]
  public private(set) var profile: NutritionProfile?
  /// The server's `updatedAt` of each row this device has seen (or the device clock, for a
  /// row created here and not sent yet). It is the `base` of the next change to that row.
  public private(set) var versions: [String: Date] = [:]
  /// Actions waiting for the server, oldest first.
  public private(set) var outbox: [LedgerAction] = []

  public init(userId: String? = nil) { self.userId = userId }

  enum CodingKeys: String, CodingKey {
    case userId, lastPulledAt, exercises, routines, plan, workouts, foods, sleeps, profile, versions, outbox
  }

  /// Every field is optional on disk, so a file written by an older build still loads.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    userId = try c.decodeIfPresent(String.self, forKey: .userId)
    lastPulledAt = try c.decodeIfPresent(Date.self, forKey: .lastPulledAt)
    exercises = try c.decodeIfPresent([String: Exercise].self, forKey: .exercises) ?? [:]
    routines = try c.decodeIfPresent([String: Routine].self, forKey: .routines) ?? [:]
    plan = try c.decodeIfPresent(WeeklyPlan.self, forKey: .plan) ?? WeeklyPlan()
    workouts = try c.decodeIfPresent([String: Workout].self, forKey: .workouts) ?? [:]
    foods = try c.decodeIfPresent([String: FoodEntry].self, forKey: .foods) ?? [:]
    sleeps = try c.decodeIfPresent([String: SleepEntry].self, forKey: .sleeps) ?? [:]
    profile = try c.decodeIfPresent(NutritionProfile.self, forKey: .profile)
    versions = try c.decodeIfPresent([String: Date].self, forKey: .versions) ?? [:]
    outbox = try c.decodeIfPresent([LedgerAction].self, forKey: .outbox) ?? []
  }

  // MARK: Reading

  /// True when both copies put the same rows on screen. Download times, versions and the
  /// outbox are left out, so a sync that changed nothing visible does not reload the screens.
  public func showsSame(as other: LocalLedger) -> Bool {
    exercises == other.exercises && routines == other.routines && plan == other.plan
      && workouts == other.workouts && foods == other.foods && sleeps == other.sleeps
      && profile == other.profile
  }

  public var pendingCount: Int { outbox.filter { $0.status == .pending }.count }
  public var conflictCount: Int { outbox.filter { $0.status == .conflict }.count }

  /// Actions the engine may send now. A conflict waits for the user.
  public var readyActions: [LedgerAction] { outbox.filter { $0.status == .pending } }

  public func hasPendingChange(for id: String) -> Bool {
    outbox.contains { action in action.items.contains { $0.id == id } }
  }

  /// The version to send as `base` for [id], nil for a row this device never saw.
  public func version(of id: String) -> Date? { versions[id] }

  /// What to call the row of [item] on the sync screen: the row as the device has it now,
  /// otherwise the name captured when the change was made (a deleted row is gone from the copy).
  /// Nil for rows without a name (sleep, the nutrition profile): the screen names the kind instead.
  public func displayName(for item: LedgerItem) -> String? {
    let current: String?
    switch item.entity {
    case .exercise: current = exercises[item.id]?.name
    case .routine: current = routines[item.id]?.title
    case .workout: current = workouts[item.id]?.title
    case .food: current = foods[item.id]?.details
    case .sleep, .profile: current = nil
    case .planDay: current = Int(item.id).flatMap { plan.routineId(for: $0) }.flatMap { routines[$0]?.title }
    }
    return [current, item.name].compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
  }

  // MARK: Writing (applied here first, sent later)

  /// Applies [action] to what the screens see and queues it for the server.
  /// [rows] are the values to show meanwhile (each upsert also carries its full row).
  public mutating func enqueue(_ action: LedgerAction, rows: LedgerRows = LedgerRows()) {
    for row in rows.exercises { exercises[row.id] = row; touch(row.id, row.updatedAt) }
    for row in rows.routines { routines[row.id] = row; touch(row.id, row.updatedAt) }
    for row in rows.workouts { workouts[row.id] = row; touch(row.id, row.updatedAt) }
    for row in rows.foods { foods[row.id] = row; touch(row.id, .now) }
    for row in rows.sleeps { sleeps[row.id] = row; touch(row.id, .now) }
    if let p = rows.profile { profile = p; touch("profile", .now) }
    for item in action.items {
      switch (item.entity, item.op) {
      case (.planDay, .upsert):
        if let day = Int(item.id), case .string(let routineId)? = item.row?["routineId"] {
          plan = plan.withDay(day, routineId: routineId)
        }
      case (.planDay, .delete):
        if let day = Int(item.id) { plan = plan.withDay(day, routineId: nil) }
      case (.exercise, .delete): exercises[item.id] = nil
      case (.routine, .delete):
        routines[item.id] = nil
        plan = plan.withoutRoutine(item.id)
      case (.workout, .delete): workouts[item.id] = nil
      case (.food, .delete): foods[item.id] = nil
      case (.sleep, .delete): sleeps[item.id] = nil
      case (_, _): break
      }
    }
    outbox.append(action)
  }

  /// A row created here has no server version yet: the device clock stands in until the
  /// server answers with its own stamp. A row already known keeps the server's.
  private mutating func touch(_ id: String, _ clock: Date) {
    if versions[id] == nil { versions[id] = clock }
  }

  // MARK: What the server answered

  /// The server wrote the action. [stamps] are the updatedAt the server gave each written
  /// row: the device adopts them as the row's version, and any change still waiting on that
  /// row is re-based on them, so it does not start from a stale time.
  public mutating func markApplied(_ actionId: UUID, stamps: [String: Date] = [:]) {
    guard let action = outbox.first(where: { $0.id == actionId }) else { return }
    for item in action.items where item.op == .delete { versions[item.id] = nil }
    outbox.removeAll { $0.id == actionId }
    for (id, stamp) in stamps {
      versions[id] = stamp
      if var row = exercises[id] { row.updatedAt = stamp; exercises[id] = row }
      if var row = routines[id] { row.updatedAt = stamp; routines[id] = row }
      if var row = workouts[id] { row.updatedAt = stamp; workouts[id] = row }
      for i in outbox.indices {
        for j in outbox[i].items.indices where outbox[i].items[j].id == id && outbox[i].items[j].base != nil {
          outbox[i].items[j].base = stamp
        }
      }
    }
  }

  /// The server refused the action because these rows were deleted there. Nothing was written.
  public mutating func markConflict(_ actionId: UUID, ids: [String]) {
    guard let i = outbox.firstIndex(where: { $0.id == actionId }) else { return }
    outbox[i].status = .conflict
    outbox[i].conflictIds = ids
  }

  /// "Use the other version": drop my change and keep the server's state. The rows it edited
  /// that were deleted there disappear here too; rows it created here go away; the others
  /// show the server's values again at the next pull.
  public mutating func useServer(_ actionId: UUID) {
    guard let action = outbox.first(where: { $0.id == actionId }) else { return }
    for item in action.items where item.op == .upsert && (action.conflictIds.contains(item.id) || item.base == nil) {
      remove(item)
    }
    outbox.removeAll { $0.id == actionId }
  }

  private mutating func remove(_ item: LedgerItem) {
    switch item.entity {
    case .exercise: exercises[item.id] = nil
    case .routine:
      routines[item.id] = nil
      plan = plan.withoutRoutine(item.id)
    case .workout: workouts[item.id] = nil
    case .food: foods[item.id] = nil
    case .sleep: sleeps[item.id] = nil
    case .planDay, .profile: break
    }
    versions[item.id] = nil
  }

  /// "Keep mine": send the action again as a restore, so it brings the deleted row back.
  public mutating func keepMine(_ actionId: UUID) {
    guard let i = outbox.firstIndex(where: { $0.id == actionId }) else { return }
    for j in outbox[i].items.indices {
      outbox[i].items[j].base = nil
      outbox[i].items[j].restore = true
      // The row is written whole: the server no longer has it to merge into.
      if outbox[i].items[j].op == .upsert { outbox[i].items[j].fields = nil }
    }
    outbox[i].status = .pending
    outbox[i].conflictIds = []
  }

  // MARK: Pulling

  /// Replaces the known rows with the server's, keeping what the user changed and has not sent yet.
  public mutating func merge(_ server: LedgerSnapshot, now: Date = .now) {
    lastPulledAt = now
    let pending = Set(outbox.flatMap { $0.items.map(\.key) })
    func key(_ entity: LedgerItem.Entity, _ id: String) -> Bool { pending.contains("\(entity.rawValue)/\(id)") }

    func merged<T: Identifiable>(
      _ entity: LedgerItem.Entity, server: [T], mine: [String: T]
    ) -> [String: T] where T.ID == String {
      var out: [String: T] = [:]
      for row in server { out[row.id] = row }
      // A row I changed and have not sent stays as I have it. A row I deleted stays deleted.
      for id in Set(out.keys).union(mine.keys) where key(entity, id) {
        out[id] = mine[id]
      }
      return out
    }

    var newVersions = server.versions
    let before = versions
    for id in pending.compactMap({ $0.split(separator: "/", maxSplits: 1).last.map(String.init) }) {
      if let mine = before[id] { newVersions[id] = mine }
    }
    exercises = merged(.exercise, server: server.exercises, mine: exercises)
    routines = merged(.routine, server: server.routines, mine: routines)
    workouts = merged(.workout, server: server.workouts, mine: workouts)
    foods = merged(.food, server: server.foods, mine: foods)
    sleeps = merged(.sleep, server: server.sleeps, mine: sleeps)
    if key(.profile, "profile") { /* keep mine */ } else { profile = server.profile }
    var days = server.plan.routineIdByWeekday
    for day in 1...7 where key(.planDay, String(day)) { days[day] = plan.routineId(for: day) }
    // A routine that is gone (deleted here and not sent yet) leaves no day pointing at it.
    plan = WeeklyPlan(routineIdByWeekday: days.filter { routines[$0.value] != nil })
    // Versions are only worth keeping for rows that exist.
    let known = Set(exercises.keys).union(routines.keys).union(workouts.keys).union(foods.keys).union(sleeps.keys)
      .union(profile == nil ? [] : ["profile"])
    versions = newVersions.filter { known.contains($0.key) }
  }
}
