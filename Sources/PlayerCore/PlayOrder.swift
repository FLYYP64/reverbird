import Foundation

public enum RepeatMode: String, Codable, Sendable { case off, all, one }

public struct PlayOrder: Sendable {
    public var shuffle = false { didSet { queue = [] } }
    public var repeatMode = RepeatMode.off
    private var queue: [UUID] = []   // losowa kolejność bieżącej rundy

    public init() {}

    /// `auto` = utwór sam się skończył (tylko wtedy działa „powtarzaj jeden”).
    public mutating func next(after current: UUID?, in ids: [UUID], auto: Bool) -> UUID? {
        guard !ids.isEmpty else { return nil }
        if auto, repeatMode == .one, let current, ids.contains(current) { return current }
        let order = shuffle ? shuffled(ids, startingAt: current) : ids
        guard let current, let i = order.firstIndex(of: current) else { return order.first }
        if i + 1 < order.count { return order[i + 1] }
        guard repeatMode == .all else { return nil }
        if shuffle {
            queue = ids.shuffled()
            return queue.first
        }
        return order.first
    }

    public mutating func previous(before current: UUID?, in ids: [UUID]) -> UUID? {
        guard !ids.isEmpty else { return nil }
        let order = shuffle ? shuffled(ids, startingAt: current) : ids
        guard let current, let i = order.firstIndex(of: current) else { return order.first }
        if i > 0 { return order[i - 1] }
        return repeatMode == .all ? order.last : order.first
    }

    private mutating func shuffled(_ ids: [UUID], startingAt current: UUID?) -> [UUID] {
        if Set(queue) != Set(ids) || queue.count != ids.count {
            queue = ids.shuffled()
            if let current, let i = queue.firstIndex(of: current) { queue.swapAt(0, i) }
        }
        return queue
    }
}
