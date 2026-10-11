import Foundation

/// Task 55 (review B, minor 12): the groups of items that are joined, pair by pair, directly or
/// through others. One for the parts in a row (`HVACPartUnion`) and the slots side by side
/// (`HVACSlotUnion`).
enum HVACConnectedGroups {
    /// Indices `0..<count` in groups, each group sorted and once, the groups by their first index;
    /// an item joined to none is a group of one.
    static func groups(count: Int, joined: (Int, Int) -> Bool) -> [[Int]] {
        var root = Array(0..<count)
        func find(_ index: Int) -> Int {
            var current = index
            while root[current] != current { current = root[current] }
            return current
        }
        for first in 0..<count {
            for second in (first + 1)..<count where joined(first, second) {
                root[find(second)] = find(first)
            }
        }
        var result: [Int: [Int]] = [:]
        for index in 0..<count { result[find(index), default: []].append(index) }
        return result.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }
}
