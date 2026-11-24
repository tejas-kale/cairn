import Foundation
import CairnModel

/// Where a newly added or re-queued item is placed in the queue.
public enum QueuePlacement: String, CaseIterable, Identifiable, Hashable, Sendable {
    case top
    case next
    case bottom

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .top: "Top"
        case .next: "Next"
        case .bottom: "Bottom"
        }
    }
}

/// An item paired with its 1-based global rank in the full unfiltered queue.
public struct RankedQueueItem<Element: Sendable>: Sendable {
    public var element: Element
    public var rank: Int

    public init(element: Element, rank: Int) {
        self.element = element
        self.rank = rank
    }
}

extension RankedQueueItem: Equatable where Element: Equatable {}
extension RankedQueueItem: Hashable where Element: Hashable {}
extension RankedQueueItem: Identifiable where Element: Identifiable {
    public var id: Element.ID { element.id }
}

/// Pure ranking, reconciliation, placement, and reordering engine for Cairn's single ranked queue.
public enum QueueEngine {
    /// Reconciles `queueOrder` against `items`:
    /// - keeps queued items (`item.status == .queued`) in `queueOrder` order (deduplicated)
    /// - removes non-queued or missing item IDs
    /// - appends any queued items missing from `queueOrder` at the bottom, sorted by `(added, title)`.
    public static func reconcile(items: [Item], queueOrder: [UUID]) -> [UUID] {
        let queued = items.filter { $0.status == .queued }
        let byID = Dictionary(queued.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var seen = Set<UUID>()
        var reconciled: [UUID] = []
        reconciled.reserveCapacity(byID.count)

        for id in queueOrder {
            if byID[id] != nil, seen.insert(id).inserted {
                reconciled.append(id)
            }
        }

        let missing = byID.values
            .filter { !seen.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.added != rhs.added {
                    return lhs.added < rhs.added
                }
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                if lhs.title != rhs.title {
                    return lhs.title < rhs.title
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        reconciled.append(contentsOf: missing.map(\.id))
        return reconciled
    }

    /// Returns queued elements in overall queue rank, optionally filtered by `typeFilter`
    /// while preserving global order and 1-based global `rank`.
    public static func orderedItems<Element: Sendable>(
        _ elements: [Element],
        queueOrder: [UUID],
        typeFilter: ItemType? = nil,
        item: (Element) -> Item
    ) -> [RankedQueueItem<Element>] {
        let extracted = elements.map(item)
        let reconciledIDs = reconcile(items: extracted, queueOrder: queueOrder)

        var elementByID: [UUID: Element] = [:]
        elementByID.reserveCapacity(elements.count)
        for element in elements {
            let model = item(element)
            if elementByID[model.id] == nil {
                elementByID[model.id] = element
            }
        }

        var ranked: [RankedQueueItem<Element>] = []
        ranked.reserveCapacity(reconciledIDs.count)

        for (index, id) in reconciledIDs.enumerated() {
            guard let element = elementByID[id] else { continue }
            let model = item(element)
            if let typeFilter, model.type != typeFilter {
                continue
            }
            ranked.append(RankedQueueItem(element: element, rank: index + 1))
        }

        return ranked
    }

    /// Convenience overload for `[Item]`.
    public static func orderedItems(
        _ items: [Item],
        queueOrder: [UUID],
        typeFilter: ItemType? = nil
    ) -> [RankedQueueItem<Item>] {
        orderedItems(items, queueOrder: queueOrder, typeFilter: typeFilter, item: { $0 })
    }

    /// Inserts `id` into `order` at `placement`, removing any existing occurrence first.
    /// `.next` inserts at index 1, or index 0 if `order` is empty.
    public static func insert(_ id: UUID, into order: [UUID], at placement: QueuePlacement) -> [UUID] {
        var result = order
        result.removeAll { $0 == id }
        switch placement {
        case .top:
            result.insert(id, at: 0)
        case .next:
            result.insert(id, at: min(1, result.count))
        case .bottom:
            result.append(id)
        }
        return result
    }

    /// Moves items within `visibleIDs` (from `fromOffsets` to `toOffset`) and maps their new order
    /// back into the global `order` without disturbing the positions or relative order of hidden items.
    public static func move(
        fromOffsets: IndexSet,
        toOffset: Int,
        in order: [UUID],
        visibleIDs: [UUID]
    ) -> [UUID] {
        guard !visibleIDs.isEmpty else { return order }
        let validOffsets = IndexSet(fromOffsets.filter { $0 >= 0 && $0 < visibleIDs.count })
        guard !validOffsets.isEmpty else { return order }

        let reorderedVisible = moveElements(in: visibleIDs, fromOffsets: validOffsets, toOffset: toOffset)
        guard reorderedVisible != visibleIDs else { return order }

        var workingOrder = order
        let existingSet = Set(workingOrder)
        for id in visibleIDs where !existingSet.contains(id) {
            workingOrder.append(id)
        }

        let visibleSet = Set(visibleIDs)
        var slots: [Int] = []
        slots.reserveCapacity(visibleIDs.count)
        var seen = Set<UUID>()
        for (index, id) in workingOrder.enumerated() where visibleSet.contains(id) && seen.insert(id).inserted {
            slots.append(index)
        }

        guard slots.count == reorderedVisible.count else { return order }
        for (slotIndex, movedID) in zip(slots, reorderedVisible) {
            workingOrder[slotIndex] = movedID
        }
        return workingOrder
    }

    private static func moveElements(in array: [UUID], fromOffsets: IndexSet, toOffset: Int) -> [UUID] {
        let clampedTarget = min(max(0, toOffset), array.count)
        let moved = fromOffsets.map { array[$0] }
        let removedBeforeTarget = fromOffsets.count(where: { $0 < clampedTarget })
        var remaining: [UUID] = []
        remaining.reserveCapacity(array.count - moved.count)
        for (index, element) in array.enumerated() where !fromOffsets.contains(index) {
            remaining.append(element)
        }
        let insertIndex = clampedTarget - removedBeforeTarget
        remaining.insert(contentsOf: moved, at: insertIndex)
        return remaining
    }
}
