import Foundation

// MARK: - Order

/// A proposed course of action awaiting the Supreme Commander's decision.
///
/// Orders are the only thing the cabinet can produce that changes the campaign,
/// and they only change it once the player has approved them. Nothing in this
/// type, or anything that consumes it, can act on its own.
struct Order: Codable, Identifiable, Hashable {
    var id = UUID()
    /// The campaign this order belongs to. Orders are stored per campaign, so
    /// two rounds never see each other's inbox.
    var campaignID: UUID?
    /// Stable identity for duplicate detection: two orders with the same key
    /// describe the same action against the same target.
    var dedupeKey: String

    var title: String
    var department: Department
    var objective: String
    /// The units, provinces or cities this order touches.
    var affectedTargets: [String]
    var requiredResources: [ResourceType: Double]
    var estimatedMinutes: Int
    var expectedBenefit: String
    var risk: String
    /// 0...1. How sure the proposing general is, given the evidence.
    var confidence: Double
    /// The reasoning, with the observations it rests on cited by id.
    var reasoning: String
    /// Ids of the observations this order depends on.
    var evidence: [UUID]

    var status: OrderStatus
    var createdAt: Date
    var expiresAt: Date?
    var decidedAt: Date?
    /// The Supreme Commander's note when modifying or rejecting.
    var commanderNote: String?
    /// Steps the player performs in the game, produced when the order is approved.
    var guidedSteps: [GuidedStep]
    /// Set when the player reports the order complete.
    var completedAt: Date?
    var failureReason: String?
    /// What the Supreme Commander recorded about whether the expected
    /// benefit arrived. Nil until recorded.
    var outcome: OrderOutcome?

    init(title: String,
         department: Department,
         objective: String,
         dedupeKey: String,
         affectedTargets: [String] = [],
         requiredResources: [ResourceType: Double] = [:],
         estimatedMinutes: Int = 0,
         expectedBenefit: String = "",
         risk: String = "",
         confidence: Double = 0.5,
         reasoning: String = "",
         evidence: [UUID] = [],
         guidedSteps: [GuidedStep] = [],
         expiresAt: Date? = nil) {
        self.title = title
        self.department = department
        self.objective = objective
        self.dedupeKey = dedupeKey
        self.affectedTargets = affectedTargets
        self.requiredResources = requiredResources
        self.estimatedMinutes = estimatedMinutes
        self.expectedBenefit = expectedBenefit
        self.risk = risk
        self.confidence = max(0, min(1, confidence))
        self.reasoning = reasoning
        self.evidence = evidence
        self.guidedSteps = guidedSteps
        self.expiresAt = expiresAt
        self.status = .pending
        self.createdAt = Date()
    }

    /// Whether this order can still be acted on.
    func isExpired(at now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return now > expiresAt
    }

    /// Confidence expressed the way a staff officer would: a band, not a decimal.
    var confidenceBand: ConfidenceBand {
        switch confidence {
        case ..<0.4: return .low
        case ..<0.7: return .moderate
        default: return .high
        }
    }

    var estimatedDuration: String {
        guard estimatedMinutes > 0 else { return "Immediate" }
        let hours = estimatedMinutes / 60
        let minutes = estimatedMinutes % 60
        if hours == 0 { return "\(minutes)m" }
        if minutes == 0 { return "\(hours)h" }
        return "\(hours)h \(minutes)m"
    }
}

enum ConfidenceBand: String, Codable {
    case low = "Low"
    case moderate = "Moderate"
    case high = "High"

    var detail: String {
        switch self {
        case .low: return "The evidence is thin. Treat this as a suggestion to investigate."
        case .moderate: return "The evidence supports this, with gaps."
        case .high: return "The evidence is solid and recent."
        }
    }
}

// MARK: - Order status

enum OrderStatus: String, Codable, CaseIterable, Identifiable {
    case pending = "Pending"
    case awaitingInformation = "Awaiting Information"
    case approved = "Approved"
    case inProgress = "In Progress"
    case completed = "Completed"
    case rejected = "Rejected"
    case failed = "Failed"
    case expired = "Expired"

    var id: String { rawValue }

    /// The statuses shown as separate sections in the Order Centre.
    static var inboxSections: [OrderStatus] {
        [.pending, .awaitingInformation, .approved, .inProgress, .completed, .rejected, .failed, .expired]
    }

    var isOpen: Bool {
        self == .pending || self == .awaitingInformation || self == .approved || self == .inProgress
    }

    var isDecided: Bool {
        self == .completed || self == .rejected || self == .failed || self == .expired
    }
}

// MARK: - Order outcome

/// Whether an order that was carried out achieved the benefit it promised.
///
/// This is the Supreme Commander's judgement, recorded on the order itself;
/// it is never an observation and never evidence. `unknown` is for a result
/// that could not be told, and counts neither way in the ranking, as does an
/// order with no outcome recorded.
enum OrderOutcome: String, Codable, CaseIterable, Identifiable {
    case achieved = "Achieved"
    case notAchieved = "Not Achieved"
    case unknown = "Unknown"

    var id: String { rawValue }
}

// MARK: - Guided execution

/// One step the player performs in the game itself.
///
/// The app cannot touch the game — Bytro's terms forbid automated access and iOS
/// gives no app the ability to drive another — so an approved order becomes a
/// checklist the player works through, then confirms.
struct GuidedStep: Codable, Hashable, Identifiable {
    var id = UUID()
    /// What to do, in the game's own vocabulary.
    var instruction: String
    /// Where in the game's interface to do it.
    var location: String
    /// What the player should see when it worked.
    var expectedResult: String

    init(instruction: String, location: String, expectedResult: String) {
        self.instruction = instruction
        self.location = location
        self.expectedResult = expectedResult
    }
}

// MARK: - Departments

/// The cabinet. Each department is a general with a defined remit.
enum Department: String, Codable, CaseIterable, Identifiable {
    case chiefOfStaff = "Chief of Staff"
    case army = "Army Command"
    case air = "Air Command"
    case naval = "Naval Command"
    case industry = "Industry"
    case production = "Production"
    case research = "Research"
    case intelligence = "Intelligence"
    case diplomacy = "Diplomacy"
    case logistics = "Logistics"
    case strategicPlanning = "Strategic Planning"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .chiefOfStaff: return "Chief"
        case .army: return "Army"
        case .air: return "Air"
        case .naval: return "Naval"
        case .industry: return "Industry"
        case .production: return "Production"
        case .research: return "Research"
        case .intelligence: return "Intel"
        case .diplomacy: return "Diplomacy"
        case .logistics: return "Logistics"
        case .strategicPlanning: return "Planning"
        }
    }

    var symbolName: String {
        switch self {
        case .chiefOfStaff: return "star.circle.fill"
        case .army: return "figure.stand.line.dotted.figure.stand"
        case .air: return "airplane"
        case .naval: return "ferry.fill"
        case .industry: return "building.2.fill"
        case .production: return "hammer.fill"
        case .research: return "flask.fill"
        case .intelligence: return "eye.fill"
        case .diplomacy: return "hand.raised.fill"
        case .logistics: return "shippingbox.fill"
        case .strategicPlanning: return "map.fill"
        }
    }

    var remit: String {
        switch self {
        case .chiefOfStaff:
            return "Coordinates the cabinet, resolves conflicting advice, and issues the daily briefing."
        case .army:
            return "Army composition, positioning, defensive gaps, and the odds of every land engagement."
        case .air:
            return "Air superiority, interception, patrol coverage, and airfield reach."
        case .naval:
            return "Fleet composition, coastal defence, convoy protection, and blockade."
        case .industry:
            return "Which buildings to raise, in which province, and what each pays back."
        case .production:
            return "What to build, where, and whether it is worth the resources."
        case .research:
            return "The technology roadmap, weighed against what the doctrine rewards."
        case .intelligence:
            return "What is known, what is guessed, and what is still dark."
        case .diplomacy:
            return "Coalitions, treaties, and the wording of every message before you send it."
        case .logistics:
            return "Travel times, supply reach, and armies that have outrun their support."
        case .strategicPlanning:
            return "The campaign in the long view: phases, alternatives, and contingencies."
        }
    }

    /// Departments that only advise and never propose a game-changing order.
    var canProposeOrders: Bool {
        self != .intelligence
    }
}
