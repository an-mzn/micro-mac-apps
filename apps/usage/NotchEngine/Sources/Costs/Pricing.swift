import Foundation
import Combine

/// USD per million tokens. OpenAI publishes separate long-context prices
/// for requests exceeding 272,000 total input tokens.
struct ModelPrice: Codable, Identifiable, Equatable, Sendable {
    struct Rates: Codable, Equatable, Sendable {
        var input: Double
        var output: Double
        var cacheRead: Double
        var cacheWrite: Double

        func cost(input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> Double {
            (Double(input) * self.input + Double(output) * self.output
                + Double(cacheRead) * self.cacheRead + Double(cacheWrite) * self.cacheWrite) / 1_000_000
        }
    }

    var id: String { model }
    var model: String
    var input: Double
    var output: Double
    var cacheRead: Double
    var cacheWrite: Double
    var longContext: Rates? = nil
    var source: String? = nil
    var contextThreshold: Int? = nil

    static let officialSource = "openai"
    static let longContextThreshold = 272_000
    static let officialSources: Set<String> = ["openai", "anthropic", "google", "mistral"]

    var standard: Rates {
        Rates(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)
    }

    /// CLI logs use dots; some catalogs use hyphens or vendor prefixes.
    static func key(_ name: String) -> String {
        name.lowercased().split(separator: "/").last.map(String.init)?
            .replacingOccurrences(of: ".", with: "-") ?? ""
    }

    static func matching(_ model: String, in prices: [ModelPrice]) -> ModelPrice? {
        let name = key(model)
        if let exact = prices.first(where: { key($0.model) == name }) { return exact }
        // Dated snapshots can use their named family price. Do not assume a
        // different model variant shares the price of a generic GPT prefix.
        let withoutDate = name.replacingOccurrences(of: #"-(?:[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{8})$"#,
                                                     with: "", options: .regularExpression)
        if withoutDate != name, let match = prices.first(where: { key($0.model) == withoutDate }) { return match }
        // Antigravity logs Gemini's thinking-effort selector as a model suffix,
        // while Google bills the underlying named model.
        if name.hasPrefix("gemini-") {
            let bare = name.replacingOccurrences(of: #"-(?:high|medium|low|minimal)$"#, with: "", options: .regularExpression)
            if bare != name { return prices.first { key($0.model) == bare } }
        }
        if name.hasPrefix("claude-"), name.hasSuffix("-thinking") {
            let base = String(name.dropLast("-thinking".count))
            return prices.first { key($0.model) == base }
        }
        return nil
    }
}

/// Editable price list and exchange rate. Costs are estimates: the CLIs bill
/// through a subscription, this is what the same tokens would cost on the API.
@MainActor
final class PriceTable: ObservableObject {
    static let shared = PriceTable()

    @Published private(set) var displayCurrency: String = UserDefaults.standard.string(forKey: "displayCurrency") ?? "USD"

    func selectDisplayCurrency(_ code: String) {
        guard Locale.commonISOCurrencyCodes.contains(code), code != displayCurrency else { return }
        displayCurrency = code
        UserDefaults.standard.set(code, forKey: "displayCurrency")
        refreshIfDue()
    }

    /// Values remain denominated in USD internally. Display conversion uses
    /// the cached daily exchange rate, with no additional polling per card.
    func displayUSD(_ amount: Double) -> String {
        guard let rate = usdRates[displayCurrency], rate > 0 else { return "—" }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.currencyCode = displayCurrency
        // The formatter's US locale otherwise retains its dollar symbol
        // for some currencies even after currencyCode changes.
        formatter.currencySymbol = ["GBP": "£", "USD": "$", "EUR": "€"][displayCurrency] ?? displayCurrency + " "
        let value = amount * rate
        formatter.minimumFractionDigits = value < 10 ? 2 : 0
        formatter.maximumFractionDigits = value < 10 ? 2 : 0
        return formatter.string(from: NSNumber(value: value)) ?? "—"
    }

    @Published var prices: [ModelPrice] { didSet { save() } }
    @Published var rate: Double { didSet { save() } }          // 1 USD = `rate` in the Mac's currency; 0 = not known yet
    var rateKnown: Bool { rate > 0 }
    @Published private(set) var usdRates: [String: Double] = ["USD": 1] {
        didSet { save() }
    }

    func dollars(_ amount: Double, currency: String) -> Double? {
        guard amount.isFinite, amount >= 0 else { return nil }
        let code = currency.uppercased()
        if code == "USD" { return amount }
        let exchangeRate = usdRates[code] ?? (code == self.currency ? rate : 0)
        return exchangeRate > 0 ? amount / exchangeRate : nil
    }
    func dollars(_ reading: UsageMonetaryReading) -> (spent: Double?, remaining: Double?) {
        func convert(_ amount: Double?) -> Double? {
            guard let amount, amount.isFinite, amount >= 0 else { return nil }
            if let key = reading.unitRate {
                return unitRates[key.rawValue].flatMap { rate in
                    let value = amount * rate
                    return value.isFinite ? value : nil
                }
            }
            return dollars(amount, currency: reading.currency)
        }
        return (convert(reading.spent), convert(reading.remaining))
    }
    @Published var pricesUpdatedAt: Date? { didSet { save() } }
    @Published private(set) var officialPricesUpdatedAt: Date? { didSet { save() } }
    @Published var rateUpdatedAt: Date? { didSet { save() } }
    @Published var lastError: String?
    @Published private(set) var unitRates: [String: Double] = Dictionary(uniqueKeysWithValues:
        ProviderUnitRate.allCases.map { ($0.rawValue, $0.verifiedSeed) }) { didSet { save() } }
    @Published private(set) var providerPricesUpdatedAt: [String: Date] = [:] { didSet { save() } }

    /// The Mac's own currency (System Settings → Language & Region).
    var currency: String { Locale.current.currency?.identifier ?? "USD" }

    static let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Codenotch/costs/prices.json")
    }()

    private struct PriceEnvelope: Codable { let prices: [ModelPrice] }

    /// Verified seed rates are available before the first network refresh.
    static let defaults: [ModelPrice] = {
        guard let url = Bundle.main.url(forResource: "prices-default", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(PriceEnvelope.self, from: data).prices) ?? []
    }()

    /// Merge by canonical identifier, preferring OpenAI's directly published
    /// rates over third-party listings and older fallback data.
    nonisolated static func merged(_ existing: [ModelPrice], with incoming: [ModelPrice]) -> [ModelPrice] {
        var values: [String: ModelPrice] = [:]
        for price in existing + incoming {
            let key = ModelPrice.key(price.model)
            guard !key.isEmpty, price.input > 0 || price.output > 0 else { continue }
            if let source = values[key]?.source, ModelPrice.officialSources.contains(source),
               price.source.map({ ModelPrice.officialSources.contains($0) }) != true { continue }
            values[key] = price
        }
        return values.values.sorted { $0.model < $1.model }
    }

    private var loading = true
    private init() {
        prices = Self.defaults
        rate = 0                                   // unknown until fetched (USD needs none)
        if Locale.current.currency?.identifier == "USD" { rate = 1 }
        if let data = try? Data(contentsOf: Self.fileURL),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let cached = try? JSONDecoder().decode(PriceEnvelope.self, from: data).prices {
                prices = Self.merged(Self.defaults, with: cached)
            }
            if let r = root["rate"] as? Double { rate = r }
            if let rates = root["usdRates"] as? [String: Double] {
                usdRates = rates.filter { $0.value.isFinite && $0.value > 0 }
                usdRates["USD"] = 1
            }
            if let t = root["pricesUpdatedAt"] as? Double { pricesUpdatedAt = Date(timeIntervalSince1970: t) }
            if let t = root["officialPricesUpdatedAt"] as? Double { officialPricesUpdatedAt = Date(timeIntervalSince1970: t) }
            if let t = root["rateUpdatedAt"] as? Double { rateUpdatedAt = Date(timeIntervalSince1970: t) }
            if let rates = root["unitRates"] as? [String: Double] {
                unitRates.merge(rates.filter { $0.value.isFinite && $0.value > 0 }) { _, latest in latest }
            }
            if let timestamps = root["providerPricesUpdatedAt"] as? [String: Double] {
                providerPricesUpdatedAt = timestamps.mapValues(Date.init(timeIntervalSince1970:))
            }
        }
        loading = false
        refreshIfDue()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshIfDue() }
        }
    }

    // MARK: Daily refresh from public sources (no keys)

    static let officialModelsURL = URL(string: "https://developers.openai.com/api/docs/pricing.md")!
    static let modelsURL = URL(string: "https://openrouter.ai/api/v1/models")!
    static let fxURL = URL(string: "https://open.er-api.com/v6/latest/USD")!

    private var refreshInFlight = false

    func refreshIfDue(force: Bool = false, includeDisplayRates: Bool = false) {
        guard !refreshInFlight else { return }
        let day: TimeInterval = 24 * 3600
        let needPrices = force || !prices.contains(where: { $0.source == "openrouter" })
            || (pricesUpdatedAt.map { Date().timeIntervalSince($0) > day } ?? true)
        let needOfficial = force || (officialPricesUpdatedAt.map { Date().timeIntervalSince($0) > day } ?? true)
        let officialCatalogs = ["anthropic": ProviderPricing.anthropicURL, "google": ProviderPricing.googleURL,
                                "mistral": ProviderPricing.mistralURL]
        let dueCatalogs = officialCatalogs.filter { force || (providerPricesUpdatedAt[$0.key].map { Date().timeIntervalSince($0) > day } ?? true) }
        let dueUnits = ProviderUnitRate.allCases.filter { force || (providerPricesUpdatedAt[$0.rawValue].map { Date().timeIntervalSince($0) > day } ?? true) }
        let compactNeedsRates = (includeDisplayRates || UserDefaults.standard.bool(forKey: "compactAIHover") || displayCurrency != "USD") && usdRates.count <= 1
        let needRate = force || compactNeedsRates || (rateUpdatedAt.map { Date().timeIntervalSince($0) > day } ?? true)
        guard needPrices || needOfficial || needRate || !dueCatalogs.isEmpty || !dueUnits.isEmpty else { return }
        refreshInFlight = true
        let currency = self.currency
        let needsForeignRates = includeDisplayRates || UserDefaults.standard.bool(forKey: "compactAIHover") || displayCurrency != "USD"
        Task.detached(priority: .utility) {
            var newPrices: [ModelPrice]?
            var official: [ModelPrice]?
            var newRate: Double?
            var newRates: [String: Double]?
            var failure: String?
            var vendorPrices: [String: [ModelPrice]] = [:]
            var vendorUnits: [String: Double] = [:]
            for (source, url) in dueCatalogs {
                do {
                    var request = URLRequest(url: url)
                    request.setValue("text/markdown, text/plain;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 20
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    let parsed: [ModelPrice]
                    switch source {
                    case "anthropic": parsed = ProviderPricing.anthropic(data)
                    case "google": parsed = ProviderPricing.google(data)
                    default: parsed = ProviderPricing.mistral(data)
                    }
                    guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
                    vendorPrices[source] = parsed
                } catch { failure = "\(source) pricing: \(error.localizedDescription)" }
            }
            for unit in dueUnits {
                do {
                    let (data, response) = try await URLSession.shared.data(from: unit.url)
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let rate = unit.parse(data)
                    else { throw URLError(.cannotParseResponse) }
                    vendorUnits[unit.rawValue] = rate
                } catch { failure = "\(unit.rawValue) pricing: \(error.localizedDescription)" }
            }
            if needOfficial {
                do {
                    let (data, response) = try await URLSession.shared.data(from: Self.officialModelsURL)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    let parsed = Self.parseOpenAIStandard(data)
                    guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
                    official = parsed
                } catch { failure = "OpenAI pricing: \(error.localizedDescription)" }
            }
            if needPrices {
                do {
                    let (data, _) = try await URLSession.shared.data(from: Self.modelsURL)
                    newPrices = Self.parseOpenRouter(data)
                } catch { failure = "OpenRouter: \(error.localizedDescription)" }
            }
            if needRate {
                if currency == "USD" && !needsForeignRates { newRate = 1 } else {
                    do {
                        let (data, _) = try await URLSession.shared.data(from: Self.fxURL)
                        if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                           let rates = root["rates"] as? [String: Double] {
                            newRates = rates.filter { $0.value.isFinite && $0.value > 0 }
                            newRate = currency == "USD" ? 1 : rates[currency]
                        }
                    } catch { failure = "FX: \(error.localizedDescription)" }
                }
            }
            let p = newPrices, verified = official, r = newRate, rates = newRates, e = failure
            let fetchedVendors = vendorPrices, fetchedUnits = vendorUnits
            await MainActor.run {
                if let p, !p.isEmpty { self.prices = Self.merged(self.prices, with: p); self.pricesUpdatedAt = Date() }
                if let verified, !verified.isEmpty {
                    self.prices = Self.merged(self.prices, with: verified)
                    self.officialPricesUpdatedAt = Date()
                }
                for (source, entries) in fetchedVendors {
                    self.prices = Self.merged(self.prices, with: entries)
                    self.providerPricesUpdatedAt[source] = Date()
                }
                for (unit, value) in fetchedUnits {
                    self.unitRates[unit] = value
                    self.providerPricesUpdatedAt[unit] = Date()
                }
                if let rates, !rates.isEmpty {
                    self.usdRates = rates
                    self.usdRates["USD"] = 1
                }
                if let r { self.rate = r; self.rateUpdatedAt = Date() }
                self.lastError = e
                self.refreshInFlight = false
            }
        }
    }

    /// OpenRouter lists prices per token; keep the vendor models we care about
    /// as USD per million, keyed the way the CLIs name them.
    nonisolated static func parseOpenRouter(_ data: Data) -> [ModelPrice] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else { return [] }
        var candidates: [String: [(vendor: String, price: ModelPrice)]] = [:]
        for m in list {
            guard let id = m["id"] as? String, !id.contains(":"),
                  id.contains("/"),
                  let pr = m["pricing"] as? [String: Any] else { continue }
            func num(_ k: String) -> Double? {
                (pr[k] as? NSNumber)?.doubleValue ?? Double((pr[k] as? String) ?? "")
            }
            guard let prompt = num("prompt"), let completion = num("completion"),
                  prompt.isFinite, completion.isFinite, prompt >= 0, completion >= 0,
                  prompt > 0 || completion > 0 else { continue }
            // "anthropic/claude-fable-5.1" → "claude-fable-5-1" (Claude Code's spelling)
            let parts = id.split(separator: "/")
            let name = String(parts.last!)
            let vendor = String(parts.first!)
            if let architecture = m["architecture"] as? [String: Any],
               let outputs = architecture["output_modalities"] as? [String], !outputs.contains("text") { continue }
            let read = num("input_cache_read") ?? prompt
            let write = num("input_cache_write") ?? prompt
            guard read.isFinite, write.isFinite, read >= 0, write >= 0 else { continue }
            let price = ModelPrice(model: name, input: prompt * 1e6, output: completion * 1e6,
                                   cacheRead: read * 1e6, cacheWrite: write * 1e6, source: "openrouter")
            candidates[ModelPrice.key(name), default: []].append((vendor, price))
        }
        return candidates.values.compactMap { entries in
            guard entries.count == 1 else { return nil }
            return entries.first?.price
        }
    }

    /// The public Markdown documentation exposes labeled Standard pricing
    /// tables. Read only those tables, never Fast or Batch pricing rows.
    nonisolated static func parseOpenAIStandard(_ data: Data) -> [ModelPrice] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var inStandard = false
        var result: [ModelPrice] = []
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("### Standard pricing data") { inStandard = true; continue }
            if inStandard && line.hasPrefix("### ") { break }
            guard inStandard, line.hasPrefix("| ") else { continue }
            let cells = line.split(separator: "|", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 11 || cells.count == 4,
                  let model = cells[0].components(separatedBy: " ").first,
                  model.hasPrefix("gpt-") || model.hasPrefix("o1") || model.hasPrefix("o3") || model.hasPrefix("o4") else { continue }
            func amount(_ index: Int) -> Double? {
                Double(cells[index].replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: ""))
            }
            guard let input = amount(1), let output = amount(2), input.isFinite, output.isFinite,
                  input >= 0, output >= 0, input > 0 || output > 0 else { continue }
            let cached = amount(3) ?? input
            let write = cells.count == 11 ? amount(4) ?? input : input
            var long: ModelPrice.Rates?
            if cells.count == 11, let li = amount(6), let lo = amount(7) {
                long = .init(input: li, output: lo, cacheRead: amount(8) ?? li, cacheWrite: amount(9) ?? li)
            }
            result.append(ModelPrice(model: model, input: input, output: output, cacheRead: cached,
                                     cacheWrite: write, longContext: long, source: ModelPrice.officialSource))
        }
        // A changed document layout must not replace the last verified catalog
        // with an empty or obviously incomplete result.
        guard result.count >= 3 else { return [] }
        return result
    }

    private func save() {
        guard !loading else { return }
        var root: [String: Any] = [
            "rate": rate,
            "usdRates": usdRates,
            "unitRates": unitRates,
            "providerPricesUpdatedAt": providerPricesUpdatedAt.mapValues(\.timeIntervalSince1970),
            "prices": (try? JSONEncoder().encode(prices)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [],
        ]
        if let t = pricesUpdatedAt { root["pricesUpdatedAt"] = t.timeIntervalSince1970 }
        if let t = officialPricesUpdatedAt { root["officialPricesUpdatedAt"] = t.timeIntervalSince1970 }
        if let t = rateUpdatedAt { root["rateUpdatedAt"] = t.timeIntervalSince1970 }
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) {
            try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }

    func price(for model: String) -> ModelPrice? {
        ModelPrice.matching(model, in: prices)
    }

    func usd(model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> Double? {
        Pricer(prices: prices, rate: 1).local(model: model, input: input, output: output,
                                             cacheRead: cacheRead, cacheWrite: cacheWrite)
    }

    /// A snapshot usable off the main thread.
    var pricer: Pricer { Pricer(prices: prices, rate: rate) }
}

struct Pricer: Sendable {
    let prices: [ModelPrice]
    let rate: Double

    func local(model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int,
               longContext: Bool? = nil) -> Double? {
        guard let price = ModelPrice.matching(model, in: prices), rate > 0 else { return nil }
        let isLong = longContext ?? (input + cacheRead + cacheWrite > (price.contextThreshold ?? ModelPrice.longContextThreshold))
        let rates = isLong ? price.longContext ?? price.standard : price.standard
        return rates.cost(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite) * rate
    }
}

enum MoneyFormat {
    static func string(_ amount: Double, currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        f.maximumFractionDigits = amount < 10 ? 2 : 0
        f.locale = L10n.locale
        return f.string(from: NSNumber(value: amount)) ?? String(format: "%.2f %@", amount, currency)
    }
    /// Monthly subscription prices retain the pennies on a provider invoice.
    static func monthly(_ amount: Double, currency: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.minimumFractionDigits = amount == amount.rounded() ? 0 : 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount) \(currency)"
    }

    /// Accept a plain number or a price bearing the current currency symbol
    /// or ISO code. Clearing the field returns to the catalog price.
    static func parseMonthly(_ text: String, currency: String, locale: Locale = .current) -> Double? {
        let whitespace = CharacterSet.whitespacesAndNewlines
        var input = text.trimmingCharacters(in: whitespace)
        if input.isEmpty { return 0 }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let affixes = [formatter.currencySymbol ?? "", currency].filter { !$0.isEmpty }
        for affix in affixes {
            if input.lowercased().hasPrefix(affix.lowercased()) {
                input = String(input.dropFirst(affix.count)).trimmingCharacters(in: whitespace)
                break
            }
            if input.lowercased().hasSuffix(affix.lowercased()) {
                input = String(input.dropLast(affix.count)).trimmingCharacters(in: whitespace)
                break
            }
        }
        let decimal = formatter.currencyDecimalSeparator ?? formatter.decimalSeparator ?? "."
        let group = formatter.currencyGroupingSeparator ?? formatter.groupingSeparator ?? ","
        let parts = input.components(separatedBy: decimal)
        guard parts.count <= 2 else { return nil }
        let whole = parts[0]
        if !group.isEmpty && whole.contains(group) {
            let groups = whole.components(separatedBy: group)
            guard let first = groups.first, (1...3).contains(first.count),
                  groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
                  groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let digits = whole.replacingOccurrences(of: group, with: "")
        let fraction = parts.count == 2 ? parts[1] : ""
        guard !digits.isEmpty || !fraction.isEmpty,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              fraction.count <= 2,
              fraction.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Double((digits.isEmpty ? "0" : digits) + (parts.count == 2 ? "." + fraction : "")),
              value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Compact figures always use the US dollar symbol.
    static func usd(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.minimumFractionDigits = amount < 10 ? 2 : 0
        formatter.maximumFractionDigits = amount < 10 ? 2 : 0
        return formatter.string(from: NSNumber(value: amount)) ?? "—"
    }

    static func tokens(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.0fk", Double(n) / 1_000) }
        return "\(n)"
    }
}


/// Turns token weights into money for one account, off the main thread.
///   subscription: monthly price × (weight of the work / weight of the whole
///                 month for that account)
///   api:          the price table, converted at the USD rate
struct CostEstimator: Sendable {
    static let weeksPerMonth = 365.25 / 12 / 7   // 4.35

    let billing: CostAccount.Billing
    let monthlyPrice: Double
    /// Credit-based seat: money per 1 % of the allowance (limit × price ÷ 100); nil otherwise.
    var creditPointValue: Double? = nil
    /// Weekly limit periods with, for each, how much of the allowance was used
    /// and the total token weight of the account's turns inside it.
    let periods: [(start: Int, end: Int, usedPct: Double, weight: Double)]
    var monthWeight: Double = 0
    let pricer: Pricer

    /// Money for one session: the week's spend (weekly price × share of the
    /// allowance used) split across that week's turns by token weight.
    func cost(at ts: Int, weight: Double, model: String, input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> Double? {
        switch billing {
        case .subscription:
            if let pointValue = creditPointValue {
                guard let p = periods.first(where: { ts >= $0.start && ts < $0.end }) ?? periods.last, p.weight > 0 else { return nil }
                return pointValue * p.usedPct * weight / p.weight
            }
            guard monthlyPrice > 0 else { return nil }
            if let p = periods.first(where: { ts >= $0.start && ts < $0.end }) ?? periods.last, p.weight > 0 {
                let weekSpend = monthlyPrice / Self.weeksPerMonth * p.usedPct / 100
                return weekSpend * weight / p.weight
            }
            // No limit periods (credit-based plan): spread the month's price over the month's tokens.
            guard monthWeight > 0 else { return nil }
            return monthlyPrice * weight / monthWeight
        case .api:
            return pricer.local(model: model, input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)
        }
    }

    static func weight(input: Int, output: Int, cacheRead: Int, cacheWrite: Int) -> Double {
        Double(input) + Double(output) * CostStore.kOutput
            + Double(cacheRead) * CostStore.kCacheRead + Double(cacheWrite) * CostStore.kCacheWrite
    }

    static func monthStart() -> Int {
        let cal = Calendar.current
        return Int(cal.date(from: cal.dateComponents([.year, .month], from: Date()))!.timeIntervalSince1970)
    }
}


/// Subscription plans and their list prices, from a JSON catalog the user can
/// edit (Application Support/Codenotch/costs/plans.json, seeded from the bundle) or point
/// at a URL that is re-read once a day. Nothing about plans lives in code.
@MainActor
final class PlanCatalog: ObservableObject {
    static let shared = PlanCatalog()

    struct Plan: Equatable { var name: String; var prices: [String: Double]; var creditUSD: Double? }

    struct Quote: Equatable {
        let amount: Double
        let convertedFromUSD: Bool
    }

    private static let bundledPlans: [String: Plan] = {
        guard let url = Bundle.main.url(forResource: "plans", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return decode(data) ?? [:]
    }()
    @Published private(set) var plans: [String: Plan] = [:]
    @Published private(set) var updatedAt: Date?

    static let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Codenotch/costs/plans.json")
    }()
    static let remoteKey = "plansURL"
    var remoteURL: String {
        get { UserDefaults.standard.string(forKey: Self.remoteKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: Self.remoteKey); objectWillChange.send(); refreshIfDue(force: true) }
    }

    private init() {
        if !FileManager.default.fileExists(atPath: Self.fileURL.path),
           let bundled = Bundle.main.url(forResource: "plans", withExtension: "json") {
            try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: bundled, to: Self.fileURL)
        }
        load()
        refreshIfDue()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshIfDue() }
        }
    }

    private func load() {
        plans = Self.bundledPlans
        guard let data = try? Data(contentsOf: Self.fileURL) else { return }
        apply(data)
        updatedAt = (try? FileManager.default.attributesOfItem(atPath: Self.fileURL.path))?[.modificationDate] as? Date
    }

    private func apply(_ data: Data) {
        guard let local = Self.decode(data) else { return }
        plans = Self.merged(bundled: Self.bundledPlans, local: local)
    }

    static func decode(_ data: Data) -> [String: Plan]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = root["plans"] as? [String: [String: Any]] else { return nil }
        var out: [String: Plan] = [:]
        for (tier, d) in list {
            let prices = (d["prices"] as? [String: Any])?.compactMapValues { ($0 as? Double) ?? ($0 as? Int).map(Double.init) } ?? [:]
            out[CodexPlan.catalogKey(tier)] = Plan(name: d["name"] as? String ?? tier,
                                                  prices: prices.filter { $0.value.isFinite && $0.value >= 0 },
                                                  creditUSD: (d["credit_usd"] as? Double) ?? (d["credit_usd"] as? Int).map(Double.init))
        }
        return out
    }

    /// Existing installations may have an older editable catalog on disk.
    /// Add new plans and currency entries while retaining user overrides.
    static func merged(bundled: [String: Plan], local: [String: Plan]) -> [String: Plan] {
        var result = bundled
        for (tier, plan) in local {
            var combined = result[tier] ?? plan
            combined.name = CodexPlan.marketedName(tier) ?? plan.name
            combined.prices.merge(plan.prices) { _, override in override }
            combined.creditUSD = plan.creditUSD ?? combined.creditUSD
            result[tier] = combined
        }
        return result
    }

    /// Re-read a remote catalog at most once a day, when one is configured.
    func refreshIfDue(force: Bool = false) {
        guard let url = URL(string: remoteURL), !remoteURL.isEmpty else { return }
        if !force, let at = updatedAt, Date().timeIntervalSince(at) < 24 * 3600 { return }
        Task.detached(priority: .utility) {
            guard let (data, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            await MainActor.run {
                self.apply(data)
                try? data.write(to: Self.fileURL, options: .atomic)
                self.updatedAt = Date()
            }
        }
    }

    func name(for tier: String) -> String {
        CodexPlan.marketedName(tier) ?? plans[CodexPlan.catalogKey(tier)]?.name
            ?? tier.replacingOccurrences(of: "default_claude_", with: "").replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Prefer an explicitly listed local price to a currency conversion.
    func quote(for tier: String, currency: String, rate: Double) -> Quote? {
        Self.quote(for: tier, currency: currency, rate: rate, plans: plans)
    }

    static func quote(for tier: String, currency: String, rate: Double, plans: [String: Plan]) -> Quote? {
        guard let plan = plans[CodexPlan.catalogKey(tier)] else { return nil }
        if let local = plan.prices[currency] { return Quote(amount: local, convertedFromUSD: false) }
        if let usd = plan.prices["USD"], rate > 0 { return Quote(amount: usd * rate, convertedFromUSD: true) }
        return nil
    }

    func monthly(for tier: String, currency: String, rate: Double) -> Double? {
        quote(for: tier, currency: currency, rate: rate)?.amount
    }

    func usd(for tier: String) -> Double? { plans[CodexPlan.catalogKey(tier)]?.prices["USD"] }
    func creditUSD(for tier: String) -> Double? { plans[CodexPlan.catalogKey(tier)]?.creditUSD }
}
