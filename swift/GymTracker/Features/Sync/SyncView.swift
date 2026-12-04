import GymCore
import SwiftUI

/// What is waiting to be sent, and the changes the server refused because the row was
/// deleted on another device. For each of those the user chooses a version.
struct SyncView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var ledger: LocalLedger?
  @State private var sending = false

  var body: some View {
    NavigationStack {
      List {
        if model.ledgerConflicts.isEmpty && model.ledgerPending == 0 {
          Section { Label(L("ledgerAllSent"), systemImage: "checkmark.circle") }
        }
        if !model.ledgerConflicts.isEmpty {
          Section {
            ForEach(model.ledgerConflicts) { action in conflictRow(action) }
          } header: {
            Text(L("ledgerConflictSection"))
          } footer: {
            Text(L("ledgerConflictExplain"))
          }
        }
        if let ledger {
          let waiting = ledger.outbox.filter { $0.status == .pending }
          if !waiting.isEmpty {
            Section(L("ledgerWaitingSection")) {
              ForEach(waiting) { action in actionLines(action, ledger: ledger) }
            }
          }
        }
        if model.ledgerPending > 0 && model.isOnline {
          Section {
            Button(L("ledgerSendNow")) { Task { await send() } }.disabled(sending)
          }
        }
      }
      .navigationTitle(L("ledgerSyncTitle"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { Button(L("close")) { dismiss() } }
      .task(id: model.dataVersion) { ledger = await model.currentLedger() }
      .task(id: model.ledgerPending) { ledger = await model.currentLedger() }
    }
  }

  private func send() async {
    sending = true
    await model.syncNow()
    sending = false
  }

  @ViewBuilder
  private func conflictRow(_ action: LedgerAction) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if let ledger {
        HStack(alignment: .top, spacing: 16) {
          VStack(alignment: .leading, spacing: 4) {
            Text(L("ledgerMineLabel")).font(.caption).foregroundStyle(.secondary)
            ForEach(Array(action.items.enumerated()), id: \.offset) { _, item in
              mineLine(item, action: action, ledger: ledger)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Divider()
          VStack(alignment: .leading, spacing: 4) {
            Text(L("ledgerServerLabel")).font(.caption).foregroundStyle(.secondary)
            // The only way a change is refused is a row deleted elsewhere, so the other
            // version of each row that was edited is "gone".
            ForEach(Array(action.items.enumerated()), id: \.offset) { _, item in
              if action.conflictIds.contains(item.id) {
                Text(name(item, ledger: ledger)).font(.subheadline)
                Text(L("ledgerServerGone")).font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      HStack {
        Button(L("ledgerKeepMine")) { Task { await model.keepMine(action.id) } }
          .buttonStyle(.borderedProminent)
        Button(L("ledgerUseServer")) { Task { await model.useServer(action.id) } }
          .buttonStyle(.bordered)
      }
    }
    .padding(.vertical, 4)
  }

  @ViewBuilder
  private func mineLine(_ item: LedgerItem, action: LedgerAction, ledger: LocalLedger) -> some View {
    if item.op == .delete {
      Text(L("ledgerDeleteLine", name(item, ledger: ledger))).font(.subheadline)
    } else {
      Text(name(item, ledger: ledger)).font(.subheadline)
      Text(kind(item.entity)).font(.footnote).foregroundStyle(.secondary)
    }
  }

  /// One line per row the action touches: what it says now, or that it deletes it.
  @ViewBuilder
  private func actionLines(_ action: LedgerAction, ledger: LocalLedger) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(action.items.enumerated()), id: \.offset) { _, item in
        if item.op == .delete {
          Text(L("ledgerDeleteLine", name(item, ledger: ledger))).font(.subheadline)
        } else {
          HStack {
            Text(name(item, ledger: ledger)).font(.subheadline)
            Spacer()
            Text(kind(item.entity)).font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
    }
  }

  /// The row's own name, or its kind when it has none (a sleep entry, the nutrition profile).
  private func name(_ item: LedgerItem, ledger: LocalLedger) -> String {
    ledger.displayName(for: item) ?? kind(item.entity)
  }

  private func kind(_ entity: LedgerItem.Entity) -> String {
    switch entity {
    case .exercise: L("ledgerKindExercise")
    case .routine: L("ledgerKindRoutine")
    case .planDay: L("ledgerKindPlan")
    case .workout: L("ledgerKindWorkout")
    case .food: L("ledgerKindFood")
    case .sleep: L("ledgerKindSleep")
    case .profile: L("ledgerKindProfile")
    }
  }
}
