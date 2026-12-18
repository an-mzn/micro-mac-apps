import Foundation

public struct Account: Codable, Equatable {
    public let type: String
    public let email: String?
    public let planType: String?
    public let workspaceName: String?
    public init(type: String, email: String?, planType: String?, workspaceName: String?) {
        self.type = type
        self.email = email
        self.planType = planType
        self.workspaceName = workspaceName
    }
}

public struct AccountRead: Decodable {
    public struct Routing: Decodable {
        public let chatgptAccountId: String?
    }
    public let account: Account?
    public let workspaceRouting: Routing?

    public func identity() throws -> Identity {
        guard let account, account.type == "chatgpt" else { throw UsageError.signIn }
        return Identity(account: account, workspaceID: workspaceRouting?.chatgptAccountId)
    }
}

public struct Identity: Codable, Equatable {
    public let account: Account
    public let workspaceID: String?

    public init(account: Account, workspaceID: String?) {
        self.account = account
        self.workspaceID = workspaceID
    }

    public var context: String {
        [account.email, account.workspaceName ?? workspaceID.map { "Workspace \($0.prefix(8))" },
         account.planType].compactMap { $0 }.joined(separator: " · ")
    }
}

public enum AllowancePeriod: CaseIterable {
    case fiveHour
    case weekly
    case monthly

    fileprivate var durations: [Int] {
        switch self {
        case .fiveHour: return [300]
        case .weekly: return [10_080]
        case .monthly: return [40_320, 43_200, 44_640]
        }
    }
}

public struct Window: Codable, Equatable {
    public let id: String
    public let bucket: String
    public let slot: String
    public let minutes: Int?
    public let used: Double
    public let reset: Date?

    public init(id: String, bucket: String, slot: String, minutes: Int?, used: Double, reset: Date?) {
        self.id = id
        self.bucket = bucket
        self.slot = slot
        self.minutes = minutes
        self.used = used
        self.reset = reset
    }

    public var bucketID: String {
        String(id.dropLast(slot.count + 1))
    }

    public var remaining: Int { Int(max(0, min(100, 100 - used)).rounded()) }

    public static func widgetAllowances(in windows: [Window]) -> [(period: AllowancePeriod, window: Window)] {
        AllowancePeriod.allCases.compactMap { period in
            windows.first { window in
                window.minutes.map(period.durations.contains) ?? false
            }.map { (period, $0) }
        }
    }

    public var title: String {
        let duration: String
        switch minutes {
        case 10_080: duration = "Weekly"
        case let value? where AllowancePeriod.monthly.durations.contains(value):
            duration = "Monthly (\(value / 1440) days)"
        case let value? where value > 0 && value % 1440 == 0: duration = "\(value / 1440) days"
        case let value? where value > 0 && value % 60 == 0: duration = "\(value / 60) hours"
        case let value? where value > 0: duration = "\(value) min"
        default: duration = slot
        }
        return "\(bucket) · \(duration)"
    }
}

public struct Limits: Decodable {
    struct ResetCredits: Decodable {
        struct Credit: Decodable {
            let expiresAt: Double?
        }

        let availableCount: Int
        let credits: [Credit]?
    }

    struct Bucket: Decodable {
        struct Credits: Decodable {
            let hasCredits: Bool
            let unlimited: Bool
            let balance: String?
        }
        struct Reading: Decodable {
            let usedPercent: Double
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        let limitId: String?
        let limitName: String?
        let primary: Reading?
        let secondary: Reading?
        let credits: Credits?
    }
    let rateLimits: Bucket?
    let rateLimitsByLimitId: [String: Bucket]?
    public let accountId: String?
    let rateLimitResetCredits: ResetCredits?

    public var bankedResetCount: Int? { rateLimitResetCredits?.availableCount }

    public var bankedResetExpirations: [Date]? {
        rateLimitResetCredits?.credits?.compactMap { credit in
            credit.expiresAt.map(Date.init(timeIntervalSince1970:))
        }
    }

    public var creditBalance: String? {
        if let credits = rateLimits?.credits ?? rateLimitsByLimitId?["codex"]?.credits {
            return credits.balance
        }
        return nil
    }

    public var unlimitedCredits: Bool? {
        if let credits = rateLimits?.credits ?? rateLimitsByLimitId?["codex"]?.credits {
            return credits.unlimited
        }
        return nil
    }

    public var windows: [Window] {
        var buckets = rateLimitsByLimitId ?? [:]
        if let legacy = rateLimits {
            let id = legacy.limitId ?? "codex"
            if buckets[id] == nil { buckets[id] = legacy }
        }
        return buckets.keys.sorted().flatMap { key -> [Window] in
            guard let bucket = buckets[key] else { return [] }
            return [("Primary", bucket.primary), ("Secondary", bucket.secondary)].compactMap { slot, reading in
                guard let reading, reading.usedPercent.isFinite else { return nil }
                return Window(id: "\(key):\(slot)", bucket: bucket.limitName ?? bucket.limitId ?? key,
                              slot: slot, minutes: reading.windowDurationMins, used: reading.usedPercent,
                              reset: reading.resetsAt.map(Date.init(timeIntervalSince1970:)))
            }
        }
    }
}

public struct Snapshot: Codable, Equatable {
    public let at: Date
    public let windows: [Window]
    public let creditBalance: String?
    public let unlimitedCredits: Bool?
    public let bankedResetCount: Int?
    public let bankedResetExpirations: [Date]?
    public let amounts: [UsageAmount]?

    public init(at: Date = Date(), windows: [Window], creditBalance: String? = nil,
                unlimitedCredits: Bool? = nil, bankedResetCount: Int? = nil,
                bankedResetExpirations: [Date]? = nil, amounts: [UsageAmount]? = nil) {
        self.at = at
        self.windows = windows
        self.creditBalance = creditBalance
        self.unlimitedCredits = unlimitedCredits
        self.bankedResetCount = bankedResetCount
        self.bankedResetExpirations = bankedResetExpirations
        self.amounts = amounts
    }

    public func hasBankedResetExpiringSoon(now: Date = Date()) -> Bool {
        nextBankedResetExpiringSoon(now: now) != nil
    }

    public func nextBankedResetExpiration(now: Date = Date()) -> Date? {
        guard let count = bankedResetCount, count > 0 else { return nil }
        return bankedResetExpirations?.filter { $0 > now }.min()
    }

    public func nextBankedResetExpiringSoon(now: Date = Date()) -> Date? {
        guard let expiration = nextBankedResetExpiration(now: now) else { return nil }
        let deadline = now.addingTimeInterval(72 * 60 * 60)
        return expiration <= deadline ? expiration : nil
    }

    public func due(interval: TimeInterval, now: Date = Date()) -> Bool {
        now.timeIntervalSince(at) >= interval || windows.contains {
            guard let reset = $0.reset else { return false }
            return reset > at && reset <= now
        }
    }
}

public struct Profile: Codable, Equatable, Identifiable {
    public let id: UUID
    public var label: String
    public var identity: Identity
    public var claudeSnapshotPath: String?
    public var antigravitySnapshotPath: String?
    public var nativeProvider: String?
    public var nativeAccountID: String?
    public var nativeStale: Bool?
    public var isEngineAccount: Bool { nativeAccountID != nil }
    public var isGrok: Bool { identity.account.type == "grok" }
    public var isCodex: Bool { identity.account.type == "chatgpt" }
    public var isClaude: Bool { claudeSnapshotPath != nil || nativeProvider == "claude" }
    public var isAntigravity: Bool { antigravitySnapshotPath != nil || nativeProvider == "gemini" }
    public var usesCodexCLI: Bool { !isEngineAccount && !isGrok && localSnapshotPath == nil }

    public static func grok(id: UUID = UUID(), label: String, usedPercentage: Double, reset: Date?) -> Profile? {
        guard (0...100).contains(usedPercentage) else { return nil }
        let account = Account(type: "grok", email: nil, planType: nil, workspaceName: "Grok · Manual")
        let window = Window(id: "grok:Weekly", bucket: "Grok", slot: "Weekly",
                            minutes: 10_080, used: usedPercentage, reset: reset)
        return Profile(id: id, label: label, identity: Identity(account: account, workspaceID: nil),
                       snapshot: Snapshot(windows: [window]))
    }

    public var billingSnapshotPath: String?
    public var billingProvider: BillingStatus? { BillingStatus(rawValue: identity.account.type) }
    public var localSnapshotPath: String? { billingSnapshotPath ?? antigravitySnapshotPath ?? claudeSnapshotPath }
    public var snapshot: Snapshot?

    public init(id: UUID, label: String, identity: Identity, snapshot: Snapshot? = nil, claudeSnapshotPath: String? = nil, antigravitySnapshotPath: String? = nil, billingSnapshotPath: String? = nil) {
        self.id = id
        self.label = label
        self.identity = identity
        self.claudeSnapshotPath = claudeSnapshotPath
        self.antigravitySnapshotPath = antigravitySnapshotPath
        self.billingSnapshotPath = billingSnapshotPath
        self.snapshot = snapshot
    }
}

public struct Configuration: Codable, Equatable {
    public var profiles: [Profile] = []
    /// Read-only projections of the engine's active accounts. Local Usage
    /// credentials and snapshot files remain owned by original profiles.
    public var integratedProfiles: [Profile]? = nil
    public var linkedProfileIDs: [UUID]? = nil
    public var displayProfiles: [Profile] {
        let linked = Set(linkedProfileIDs ?? [])
        let native = integratedProfiles ?? []
        return profiles.filter { !linked.contains($0.id) } + native
    }
    public var lastRefreshed: Date?
    public var minutes = 15
    public var binary: String?
    public var menuProfile: UUID?
    public var menuWindow: String?
    public var menuWeeklyWindow: String?
    public var menuShowsMostAvailable: Bool? = true
    public var menuShowsLogo: Bool? = true
    public var resetDisplayTimeLeft: Bool? = true
    public var automaticAccountSorting: Bool? = true
    public var accountSortOrder: String? = "mostAvailable"
    public init() {}

    public var mostAvailable: (profile: Profile, window: Window)? {
        displayProfiles.compactMap { profile -> (profile: Profile, window: Window)? in
            let windows = (profile.snapshot?.windows ?? []).filter { $0.minutes == 300 || $0.minutes == 10_080 }
            let primary = windows.filter { $0.bucketID == "codex" }
            let candidates = primary.isEmpty ? windows : primary
            let window = candidates.first { $0.minutes == 300 } ?? candidates.first { $0.minutes == 10_080 }
            return window.map { (profile, $0) }
        }.max { $0.window.remaining < $1.window.remaining }
    }

    private enum CodingKeys: String, CodingKey {
        case profiles, integratedProfiles, linkedProfileIDs, lastRefreshed, minutes, binary, menuProfile, menuWindow, menuWeeklyWindow
        case menuShowsMostAvailable, menuShowsLogo, resetDisplayTimeLeft, automaticAccountSorting, accountSortOrder
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try values.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        integratedProfiles = try values.decodeIfPresent([Profile].self, forKey: .integratedProfiles)
        linkedProfileIDs = try values.decodeIfPresent([UUID].self, forKey: .linkedProfileIDs)
        lastRefreshed = try values.decodeIfPresent(Date.self, forKey: .lastRefreshed)
        minutes = try values.decodeIfPresent(Int.self, forKey: .minutes) ?? 15
        binary = try values.decodeIfPresent(String.self, forKey: .binary)
        menuProfile = try values.decodeIfPresent(UUID.self, forKey: .menuProfile)
        menuWindow = try values.decodeIfPresent(String.self, forKey: .menuWindow)
        menuWeeklyWindow = try values.decodeIfPresent(String.self, forKey: .menuWeeklyWindow)
        menuShowsMostAvailable = try values.decodeIfPresent(Bool.self, forKey: .menuShowsMostAvailable)
        menuShowsLogo = try values.decodeIfPresent(Bool.self, forKey: .menuShowsLogo)
        resetDisplayTimeLeft = try values.decodeIfPresent(Bool.self, forKey: .resetDisplayTimeLeft)
        automaticAccountSorting = try values.decodeIfPresent(Bool.self, forKey: .automaticAccountSorting)
        accountSortOrder = try values.decodeIfPresent(String.self, forKey: .accountSortOrder)
    }
}

public enum UsageError: LocalizedError, Equatable {
    case cli, isolation, signIn, offline, timeout, cancelled, malformed, exited, rejected, device

    public var errorDescription: String? {
        switch self {
        case .cli: return "CLI unavailable"
        case .isolation: return "Could not validate the private profile directory"
        case .signIn: return "Sign-in required"
        case .offline: return "Offline or usage service unreachable"
        case .timeout: return "Request timed out"
        case .cancelled: return "Cancelled"
        case .malformed: return "Unexpected Codex response"
        case .exited: return "Codex exited unexpectedly"
        case .rejected: return "Codex could not complete the request"
        case .device: return "Device sign-in failed. Check that device code authorization is enabled in ChatGPT settings and allowed by your workspace."
        }
    }
}
