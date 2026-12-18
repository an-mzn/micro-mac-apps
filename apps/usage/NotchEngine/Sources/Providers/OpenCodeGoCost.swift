import Foundation
import SQLite3

/// Money recorded by OpenCode itself for Go calls. Its public model list
/// supplies prices when older clients have tokens but no recorded cost.
enum OpenCodeGoCost {
    static let endpoint = URL(string: "https://opencode.ai/inference/go/v1/models")!

    struct Rate: Sendable {
        let input: Double
        let output: Double
        let cacheRead: Double?
        let cacheWrite: Double?
    }

    static func rates(from data: Data) -> [String: Rate] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["data"] as? [[String: Any]] else { return [:] }
        var rates: [String: Rate] = [:]
        func amount(_ value: Any?) -> Double? {
            guard let number = value as? NSNumber, number.doubleValue.isFinite,
                  number.doubleValue >= 0 else { return nil }
            return number.doubleValue
        }
        for model in models {
            guard let id = model["id"] as? String,
                  let cost = model["cost"] as? [String: Any],
                  cost["multipliers"] == nil,
                  let text = cost["text"] as? [String: Any],
                  let input = text["input"] as? [String: Any],
                  let output = text["output"] as? [String: Any],
                  let inputPrice = amount(input["price"]),
                  let outputPrice = amount(output["price"]) else { continue }
            let cache = input["cache"] as? [String: Any]
            rates[id] = Rate(input: inputPrice, output: outputPrice,
                             cacheRead: amount(cache?["read"]), cacheWrite: amount(cache?["write"]))
        }
        return rates
    }

    static func readings(windows: [LimitWindow], database: URL,
                         rates: [String: Rate], now: Date = Date()) -> [LimitWindow] {
        let periods = windows.compactMap { CompactSpendPeriod(window: $0, now: now) }
        guard let earliest = periods.map(\.startsAt).min(),
              let db = SQLiteStore.open(database) else { return windows }
        defer { sqlite3_close(db) }
        guard let schema = OpenCodeSchema.of(db) else { return windows }
        let table = schema == .v2 ? "session_message" : "message"
        let rows = SQLiteStore.rows(in: db, sql: """
            SELECT time_created, json_extract(data, '$.cost'),
                   COALESCE(json_extract(data, '$.model.modelID'), json_extract(data, '$.modelID')),
                   json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.output'),
                   json_extract(data, '$.tokens.reasoning'), json_extract(data, '$.tokens.cache.read'),
                   json_extract(data, '$.tokens.cache.write'), json_extract(data, '$.tokens.total')
            FROM \(table)
            WHERE \(OpenCodeSchema.assistantPredicate(for: schema))
              AND COALESCE(json_extract(data, '$.model.providerID'), json_extract(data, '$.providerID')) = 'opencode-go'
              AND time_created >= \(earliest * 1000)
            """, columns: 9)
        return windows.map { window in
            guard let period = CompactSpendPeriod(window: window, now: now) else { return window }
            var spent = 0.0
            var calls = 0
            for row in rows {
                guard let timestamp = Int(row[0]), timestamp >= period.startsAt * 1000,
                      timestamp <= Int(now.timeIntervalSince1970 * 1000) else { continue }
                let counts = (3...7).map { Int(row[$0]) ?? 0 }
                let total = counts.reduce(0, +)
                guard total > 0 || (Int(row[8]) ?? 0) > 0 else { continue }
                calls += 1
                if let cost = Double(row[1]), cost.isFinite, cost > 0 {
                    spent += cost
                    continue
                }
                guard let rate = rates[row[2]], Int(row[3]) != nil, Int(row[4]) != nil,
                      counts.allSatisfy({ $0 >= 0 }), total >= (Int(row[8]) ?? 0),
                      counts[3] == 0 || rate.cacheRead != nil,
                      counts[4] == 0 || rate.cacheWrite != nil else { return window }
                spent += (Double(counts[0]) * rate.input + Double(counts[1] + counts[2]) * rate.output
                          + Double(counts[3]) * (rate.cacheRead ?? 0)
                          + Double(counts[4]) * (rate.cacheWrite ?? 0)) / 1_000_000
            }
            guard calls > 0, spent.isFinite else { return window }
            let fraction = window.usedFraction
            let left = fraction.flatMap { value in
                value >= 0.03 && value <= 1 && spent > 0 ? spent / value * (1 - value) : nil
            }
            return LimitWindow(id: window.id, group: window.group, label: window.label,
                               usedFraction: fraction, remaining: window.remaining, used: window.used,
                               usedText: window.usedText, detail: window.detail,
                               money: window.money, monetary: .init(spent: spent, remaining: left),
                               resetsAt: window.resetsAt, duration: window.duration,
                               bandOverride: window.bandOverride, prefersUsedText: window.prefersUsedText)
        }
    }
}
