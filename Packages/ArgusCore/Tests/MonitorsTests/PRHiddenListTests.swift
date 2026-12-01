import Testing

@testable import Monitors

private struct FakeIdentifiable: Identifiable, Equatable {
    let id: Int
}

@Suite("PRHiddenList")
struct PRHiddenListTests {
    @Test("hiding an id reports a change the first time, not on repeat")
    func hideReportsChangeOnce() {
        var list = PRHiddenList()
        let firstHide = list.hide(1, updatedAt: "t1")
        #expect(firstHide)
        #expect(list.ids == [1])
        let secondHide = list.hide(1, updatedAt: "t2")
        #expect(!secondHide)
    }

    @Test("reveal removes only the given ids and reports whether anything changed")
    func revealRemovesGivenIDs() {
        var list = PRHiddenList(entries: [1: "a", 2: "b", 3: "c"])
        let firstReveal = list.reveal([2])
        #expect(firstReveal)
        #expect(list.ids == [1, 3])
        let secondReveal = list.reveal([2])
        #expect(!secondReveal)
        let thirdReveal = list.reveal([1, 3, 99])
        #expect(thirdReveal)
        #expect(list.ids.isEmpty)
    }

    @Test("reconcile drops ids no longer present and reports whether anything changed")
    func reconcileDropsAbsentIDs() {
        var list = PRHiddenList(entries: [1: "a", 2: "b", 3: "c"])
        let first = list.reconcile(current: [2: "b", 3: "c", 4: "d"])
        #expect(first)
        #expect(list.ids == [2, 3])
        let second = list.reconcile(current: [2: "b", 3: "c", 4: "d"])
        #expect(!second)
    }

    @Test("reconcile un-hides a PR whose activity signature changed and keeps unchanged ones hidden")
    func reconcileUnhidesChangedPR() {
        var list = PRHiddenList(entries: [1: "v1:a|0|0|0", 2: "v1:b|0|0|0"])
        let changed = list.reconcile(current: [1: "v1:a|1|0|0", 2: "v1:b|0|0|0"])
        #expect(changed)
        #expect(list.ids == [2])
    }

    @Test("reconcile adopts the signature for a nil or legacy baseline and keeps it hidden")
    func reconcileAdoptsBaseline() {
        var list = PRHiddenList(entries: [1: nil, 2: "2026-01-01T00:00:00Z"])
        let adopted = list.reconcile(current: [1: "v1:a|0|0|0", 2: "v1:b|0|0|0"])
        #expect(adopted)
        #expect(list.entries == [1: "v1:a|0|0|0", 2: "v1:b|0|0|0"])
    }

    @Test("reconcile ignores a missing current signature")
    func reconcileIgnoresNilSignature() {
        var list = PRHiddenList(entries: [1: "v1:a|0|0|0"])
        let changed = list.reconcile(current: [1: nil])
        #expect(!changed)
        #expect(list.ids == [1])
    }

    @Test("split partitions in order, hidden ids landing in the hidden list")
    func splitPartitionsInOrder() {
        let list = PRHiddenList(entries: [2: "b"])
        let items = [FakeIdentifiable(id: 1), FakeIdentifiable(id: 2), FakeIdentifiable(id: 3)]
        let (visible, hidden) = list.split(items)
        #expect(visible == [FakeIdentifiable(id: 1), FakeIdentifiable(id: 3)])
        #expect(hidden == [FakeIdentifiable(id: 2)])
    }

    @Test("split with an empty hidden set leaves everything visible")
    func splitWithNoHiddenIDs() {
        let list = PRHiddenList()
        let items = [FakeIdentifiable(id: 1), FakeIdentifiable(id: 2)]
        let (visible, hidden) = list.split(items)
        #expect(visible == items)
        #expect(hidden.isEmpty)
    }
}
