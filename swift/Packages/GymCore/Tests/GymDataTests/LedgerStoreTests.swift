import Foundation
import GymCore
import Testing

@testable import GymData

private let when = Date(timeIntervalSince1970: 1_800_000_000)

private func root() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("gym-ledger-\(UUID().uuidString)", isDirectory: true)
}

private func ledger(_ user: String, exercise id: String = "x") -> LocalLedger {
  var l = LocalLedger(userId: user)
  let e = Exercise(id: id, name: "Press", createdAt: when, updatedAt: when)
  let action = LedgerAction(
    label: "save exercise", items: [LedgerItem(entity: .exercise, op: .upsert, id: id, row: LedgerItem.exerciseRow(e))])
  l.enqueue(action, rows: LedgerRows(exercises: [e]))
  return l
}

@Suite struct LedgerStoreTests {
  @Test func missingFileGivesAnEmptyLedgerForThatUser() async {
    let store = LedgerStore(root: root())
    let l = await store.load(userId: "u")
    #expect(l.userId == "u")
    #expect(l.outbox.isEmpty)
    #expect(l.lastPulledAt == nil)
  }

  @Test func unsentChangesSurviveARestart() async throws {
    let dir = root()
    try await LedgerStore(root: dir).save(ledger("u"))
    let reopened = await LedgerStore(root: dir).load(userId: "u")
    #expect(reopened.outbox.count == 1)
    #expect(reopened.exercises["x"]?.name == "Press")
  }

  @Test func usersAreKeptApart() async throws {
    let store = LedgerStore(root: root())
    try await store.save(ledger("a", exercise: "a1"))
    try await store.save(ledger("b", exercise: "b1"))
    #expect(await store.load(userId: "a").exercises.keys.sorted() == ["a1"])
    #expect(await store.load(userId: "b").exercises.keys.sorted() == ["b1"])
  }

  @Test func signOutErasesOnlyThatUser() async throws {
    let store = LedgerStore(root: root())
    try await store.save(ledger("a"))
    try await store.save(ledger("b"))
    try await store.erase(userId: "a")
    #expect(await store.load(userId: "a").outbox.isEmpty)
    #expect(await store.load(userId: "b").outbox.count == 1)
  }

  @Test func unreadableFileIsMovedAsideNotDeleted() async throws {
    let dir = root()
    let store = LedgerStore(root: dir)
    try await store.save(ledger("u"))
    let file = dir.appendingPathComponent("u/ledger.json")
    try Data("not json".utf8).write(to: file)

    let l = await store.load(userId: "u")
    #expect(l.outbox.isEmpty)
    #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("u/ledger.unreadable.json").path))
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }
}
