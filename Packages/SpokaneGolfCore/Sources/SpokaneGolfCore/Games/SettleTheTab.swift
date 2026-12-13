import Foundation

public struct TabTransfer: Equatable, Codable, Sendable {
    public let from: String
    public let to: String
    public let cents: Cents

    public init(from: String, to: String, cents: Cents) {
        self.from = from
        self.to = to
        self.cents = cents
    }
}

public enum SettleTheTab {
    /// Adds up per-game net maps player by player.
    public static func combine(_ results: [[String: Cents]]) -> [String: Cents] {
        var total: [String: Cents] = [:]
        for result in results { for (id, v) in result { total[id, default: 0] += v } }
        return total
    }

    /// Cents left over when the nets do not sum to zero (positive: more owed to players than owed by players).
    public static func unbalancedCents(_ net: [String: Cents]) -> Cents {
        Cents(net.values.reduce(Int64(0)) { $0 + Int64($1) })
    }

    /// Greedy netting: the largest debtor pays the largest creditor until one side runs out.
    /// Ties break by playerID ascending, so output is deterministic.
    public static func transfers(for net: [String: Cents]) -> [TabTransfer] {
        var debtors = net.filter { $0.value < 0 }.map { ($0.key, -Int64($0.value)) }
        var creditors = net.filter { $0.value > 0 }.map { ($0.key, Int64($0.value)) }
        func order(_ l: (String, Int64), _ r: (String, Int64)) -> Bool { l.1 != r.1 ? l.1 > r.1 : l.0 < r.0 }
        var result: [TabTransfer] = []
        while !debtors.isEmpty && !creditors.isEmpty {
            debtors.sort(by: order)
            creditors.sort(by: order)
            let amount = min(debtors[0].1, creditors[0].1)
            result.append(TabTransfer(from: debtors[0].0, to: creditors[0].0, cents: Cents(amount)))
            debtors[0].1 -= amount
            creditors[0].1 -= amount
            if debtors[0].1 == 0 { debtors.removeFirst() }
            if creditors[0].1 == 0 { creditors.removeFirst() }
        }
        return result
    }

    /// "Dana pays Mike $12.50". Unknown names fall back to the player ID.
    public static func lines(_ transfers: [TabTransfer], names: [String: String]) -> [String] {
        transfers.map { "\(names[$0.from] ?? $0.from) pays \(names[$0.to] ?? $0.to) \(centsToDollarsString($0.cents))" }
    }
}
