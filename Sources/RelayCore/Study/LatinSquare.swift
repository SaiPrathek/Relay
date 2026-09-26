import Foundation

/// Counterbalancing for a within-subjects study.
public enum LatinSquare {
    /// A balanced Latin square (Williams design): every condition appears once in each
    /// position and every condition follows every other equally often, which balances
    /// first-order carry-over. For an odd number of conditions the square is followed
    /// by its mirror image, giving 2n orders.
    public static func balanced(_ n: Int) -> [[Int]] {
        guard n > 0 else { return [] }
        var first: [Int] = [0]
        var low = 1, high = n - 1
        while first.count < n {
            first.append(low)
            low += 1
            if first.count < n {
                first.append(high)
                high -= 1
            }
        }
        let rows = (0..<n).map { shift in first.map { ($0 + shift) % n } }
        return n % 2 == 0 ? rows : rows + rows.map { $0.reversed() }
    }

    /// A plain cyclic square: each item once per position.
    public static func cyclic(_ n: Int) -> [[Int]] {
        (0..<n).map { shift in (0..<n).map { ($0 + shift) % n } }
    }

    /// Participant number from a code such as "P07" (1-based), or nil.
    public static func number(_ participant: String) -> Int? {
        Int(participant.filter(\.isNumber)).flatMap { $0 > 0 ? $0 : nil }
    }

    /// The study plan for one participant: condition order from the balanced square and
    /// dashboard scenario variants from an independent cyclic square, so a variant is
    /// never tied to a condition.
    public static func plan(participant: String, conditions: [String], variants: [String]) -> [(condition: String, variant: String)] {
        let p = (number(participant) ?? 1) - 1
        let c = balanced(conditions.count), v = cyclic(variants.count)
        // A different step for variants (2p, not p) so a condition is not always paired
        // with the same variant.
        let order = c[p % c.count], variantOrder = v[(2 * p + p / c.count) % v.count]
        return order.enumerated().map { i, ci in (conditions[ci], variants[variantOrder[i % variants.count]]) }
    }
}
