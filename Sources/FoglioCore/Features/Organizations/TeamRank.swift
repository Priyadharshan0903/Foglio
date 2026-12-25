#if FOGLIO_DEV
import Foundation

/// A card's place on the team board, as text that sorts by its characters. Moving a
/// card changes only its own rank, so two people can reorder the board at once.
///
/// Six characters hold a whole number, which leaves room to add cards at either end.
/// Extra characters are a fraction, for a card dropped between two neighbors.
enum TeamRank {
    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)
    private static let whole = 6, longest = 64
    private static let limit = (0..<whole).reduce(1) { value, _ in value * 62 }

    /// Ranks for tasks in this order. Keeps as many current ranks as possible, so
    /// one moved card gives one change to send.
    static func assign(_ order: [UUID], keeping current: [UUID: String]) -> [UUID: String] {
        let kept = longestRun(order.compactMap { id in current[id].map { (id, $0) } })
        var result: [UUID: String] = [:], waiting: [UUID] = [], previous: String?
        func place(before next: String?) -> Bool {
            guard let ranks = between(previous, next, count: waiting.count) else { return false }
            for (id, rank) in zip(waiting, ranks) { result[id] = rank }
            waiting.removeAll()
            return true
        }
        for id in order {
            guard kept.contains(id), let rank = current[id] else { waiting.append(id); continue }
            guard place(before: rank) else { return fresh(order) }
            result[id] = rank
            previous = rank
        }
        return place(before: nil) ? result : fresh(order)
    }

    private static func fresh(_ order: [UUID]) -> [UUID: String] {
        let start = (limit - order.count) / 2
        return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, text(start + $0)) })
    }

    /// The most tasks that can stay where they are, by longest increasing subsequence.
    private static func longestRun(_ items: [(id: UUID, rank: String)]) -> Set<UUID> {
        var ends: [Int] = [], previous = [Int?](repeating: nil, count: items.count)
        for i in items.indices {
            var low = 0, high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if items[ends[middle]].rank < items[i].rank { low = middle + 1 } else { high = middle }
            }
            previous[i] = low > 0 ? ends[low - 1] : nil
            if low == ends.count { ends.append(i) } else { ends[low] = i }
        }
        var result = Set<UUID>(), next = ends.last
        while let i = next { result.insert(items[i].id); next = previous[i] }
        return result
    }

    /// `nil` when there is no room left, and the whole board needs new ranks.
    static func between(_ low: String?, _ high: String?, count: Int) -> [String]? {
        guard count > 0 else { return [] }
        let first = low.map(number), last = high.map(number)
        let start: Int, step: Int
        switch (first, last) {
        case (nil, nil): (start, step) = ((limit - count) / 2, 1)
        case let (first?, nil): (start, step) = (first + 1, 1)
        case let (nil, last?): (start, step) = (last - count, 1)
        case let (first?, last?):
            step = (last - first) / (count + 1)
            start = first + step
        }
        if step > 0 {
            guard start >= 0, start + step * (count - 1) < limit else { return nil }
            return (0..<count).map { text(start + step * $0) }
        }
        var ranks: [String] = [], previous = low ?? ""
        for _ in 0..<count {
            let next = String(decoding: middle(values(previous), high.map(values)).map { digits[$0] }, as: UTF8.self)
            guard next > previous, next < (high ?? "~"), next.utf8.count <= longest else { return nil }
            ranks.append(next)
            previous = next
        }
        return ranks
    }

    private static func middle(_ low: [Int], _ high: [Int]?) -> [Int] {
        if let high {
            var shared = 0
            while shared < high.count, (shared < low.count ? low[shared] : 0) == high[shared] { shared += 1 }
            if shared == high.count { return high }
            if shared > 0 { return high.prefix(shared) + middle(Array(low.dropFirst(shared)), Array(high.dropFirst(shared))) }
        }
        let first = low.first ?? 0, last = high?.first ?? 62
        if last - first > 1 { return [(first + last) / 2] }
        if let high, high.count > 1 { return [last] }
        return [first] + middle(Array(low.dropFirst()), nil)
    }

    private static func values(_ rank: String) -> [Int] { rank.utf8.map { digits.firstIndex(of: $0) ?? 0 } }
    private static func number(_ rank: String) -> Int {
        let values = values(rank)
        return (0..<whole).reduce(0) { $0 * 62 + ($1 < values.count ? values[$1] : 0) }
    }
    private static func text(_ number: Int) -> String {
        var number = number, result: [UInt8] = []
        for _ in 0..<whole { result.insert(digits[number % 62], at: 0); number /= 62 }
        return String(decoding: result, as: UTF8.self)
    }
}
#endif
