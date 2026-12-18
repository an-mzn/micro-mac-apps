import Foundation

/// Published replacement-price rates for units explicitly identified by the
/// provider as credits. A request count is never treated as a credit count.
enum ProviderUnitRate: String, Codable, CaseIterable, Sendable {
    case kiroCredit, qoderCredit, githubAICredit

    var url: URL {
        switch self {
        case .kiroCredit: return URL(string: "https://kiro.dev/docs/billing/add-on-credits/")!
        case .qoderCredit: return URL(string: "https://docs.qoder.com/account/pricing")!
        case .githubAICredit: return URL(string: "https://docs.github.com/en/billing/concepts/product-billing/github-copilot-billing.md")!
        }
    }

    var verifiedSeed: Double {
        switch self {
        case .kiroCredit: return 0.04
        case .qoderCredit: return 20.0 / 1500
        case .githubAICredit: return 0.01
        }
    }

    func parse(_ data: Data) -> Double? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        let text = ProviderPricing.plain(raw)
        let decimal = #"([0-9]+(?:\.[0-9]+)?)"#
        let value: Double?
        switch self {
        case .kiroCredit:
            value = ProviderPricing.captures(#"\$"# + decimal + #"\s*(?:per\s+|/\s*)credit\b"#, in: text)?.first.flatMap(Double.init)
        case .githubAICredit:
            value = ProviderPricing.captures(#"1\s+AI\s+credit\s*=\s*\$"# + decimal + #"\s*USD"#, in: text)?.first.flatMap(Double.init)
        case .qoderCredit:
            let parts = ProviderPricing.captures(#"\$"# + decimal + #"\s*(?:USD\s*)?/\s*([0-9,]+)\s*Credits"#, in: text)
            if let parts, parts.count == 2, let price = Double(parts[0]),
               let count = Double(parts[1].replacingOccurrences(of: ",", with: "")), count > 0 {
                value = price / count
            } else { value = nil }
        }
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
}

/// Strict extractors for vendor-published standard text-generation prices.
/// Incompatible modalities, tool fees and unpublished rates are not guessed.
enum ProviderPricing {
    static let anthropicURL = URL(string: "https://platform.claude.com/docs/en/about-claude/pricing.md")!
    static let googleURL = URL(string: "https://ai.google.dev/gemini-api/docs/pricing.md")!
    static let mistralURL = URL(string: "https://docs.mistral.ai/inference/pricing.md")!

    static func captures(_ pattern: String, in text: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#36;", with: "$")
            .replacingOccurrences(of: #"\u002F"#, with: "/")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func amounts(_ text: String) -> [Double] {
        let regex = try! NSRegularExpression(pattern: #"\$([0-9][\d,]*(?:\.\d+)?)"#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).flatMap { Double(text[$0].replacingOccurrences(of: ",", with: "")) }
        }
    }

    static func anthropic(_ data: Data) -> [ModelPrice] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var prices: [String: ModelPrice] = [:]
        var inTable = false
        for line in text.components(separatedBy: .newlines) {
            if line.contains("| Model | Base input tokens | 5m cache writes |") { inTable = true; continue }
            guard inTable else { continue }
            guard line.hasPrefix("|") else { break }
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 6, let name = captures(#"^(Claude [A-Za-z]+ [0-9.]+)"#, in: cells[0])?.first,
                  let input = amounts(cells[1]).first, let shortWrite = amounts(cells[2]).first,
                  let read = amounts(cells[4]).first, let output = amounts(cells[5]).first else { continue }
            let key = ModelPrice.key(name.replacingOccurrences(of: " ", with: "-"))
            let rates = ModelPrice.Rates(input: input, output: output, cacheRead: read, cacheWrite: shortWrite)
            if cells[0].contains("prompts over"), var previous = prices[key] {
                previous.longContext = rates
                previous.contextThreshold = 100_000
                prices[key] = previous
            } else {
                prices[key] = ModelPrice(model: key, input: input, output: output, cacheRead: read,
                                         cacheWrite: shortWrite, source: "anthropic")
            }
        }
        return prices.count >= 3 ? Array(prices.values) : []
    }

    static func google(_ data: Data) -> [ModelPrice] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        let sections = text.components(separatedBy: "\n## ")
        var result: [ModelPrice] = []
        for section in sections {
            let heading = section.components(separatedBy: .newlines).first ?? ""
            guard let model = captures(#"\{#(gemini-[a-z0-9.\-]+)\}"#, in: heading)?.first,
                  !["live", "image", "tts", "transcribe", "embedding", "robotics", "omni"].contains(where: model.contains),
                  let table = captures(#"Standard\s*<table>(.*?)</table>"#, in: section)?.first else { continue }
            func rate(_ pattern: String) -> Double? {
                guard let row = captures(pattern + #".*?</t[dh]>\s*<t[dh]>.*?</t[dh]>\s*<t[dh]>(.*?)</t[dh]>"#, in: table)?.first else { return nil }
                let values = amounts(row)
                // The single-token text rate is the first documented rate.
                // Reject promotional transitions and context tiers whose
                // effective dates or thresholds aren't encoded in this row.
                if row.range(of: "starting", options: .caseInsensitive) != nil
                    || row.range(of: "prompt", options: .caseInsensitive) != nil { return nil }
                return values.first
            }
            guard let input = rate(#"Input price"#), let output = rate(#"Output price"#),
                  input > 0 || output > 0 else { continue }
            let cacheRead = rate(#"Context caching price"#) ?? input
            result.append(ModelPrice(model: model, input: input, output: output, cacheRead: cacheRead,
                                     cacheWrite: input, source: "google"))
        }
        return result
    }

    static func mistral(_ data: Data) -> [ModelPrice] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var result: [ModelPrice] = []
        for line in text.components(separatedBy: .newlines) {
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 4,
                  let id = captures(#"/llms/models/((?:mistral|ministral|magistral)-[a-z0-9-]+)/llms.txt"#, in: cells[0])?.first,
                  cells[1].contains("/M Tokens"), cells[3].contains("/M Tokens"),
                  let input = amounts(cells[1]).first, let output = amounts(cells[3]).first else { continue }
            result.append(ModelPrice(model: id, input: input, output: output,
                                     cacheRead: amounts(cells[2]).first ?? input, cacheWrite: input, source: "mistral"))
        }
        return result
    }
}
