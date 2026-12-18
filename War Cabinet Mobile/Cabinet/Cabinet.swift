import Foundation

// MARK: - Briefing

/// The cabinet's output for one sitting: what each general found, what the
/// Chief of Staff made of it, and which findings became orders.
///
/// A briefing is produced on demand and is never applied to the campaign. Only
/// the player, through the Order Centre, changes anything.
struct Briefing: Identifiable {
    var id = UUID()
    var campaignID: UUID
    var generatedAt: Date
    var findings: [Finding]
    /// Cross-department conflicts the Chief of Staff identified.
    var conflicts: [Conflict]
    /// The Chief's own summary, in priority order.
    var priorities: [String]
    var nationalStatus: OperationalStatus
    /// How many of the cabinet's findings rest on usable evidence.
    var evidenceQuality: EvidenceQuality

    struct Conflict: Identifiable, Hashable {
        var id = UUID()
        var title: String
        var detail: String
        var departments: [Department]
        var resolution: String
    }

    struct EvidenceQuality: Hashable {
        var observed: Int
        var estimated: Int
        var unreadable: Int

        var total: Int { observed + estimated + unreadable }

        var summary: String {
            guard total > 0 else { return "No observations" }
            if unreadable == total { return "Nothing readable" }
            return "\(observed) observed · \(estimated) estimated"
        }
    }

    var openFindings: [Finding] {
        findings.filter { $0.severity != .sound }
    }
}

// MARK: - Cabinet

/// Runs the cabinet over a campaign.
///
/// This is deliberately a pure function of campaign state: no network, no model
/// download, no subscription. The generals are rule engines, which makes them
/// fast, auditable, and usable with the phone in aeroplane mode. Where a rule
/// cannot be applied because the evidence is missing, the general says so rather
/// than guessing.
enum Cabinet {

    static func convene(on campaign: Campaign, now: Date = Date()) -> Briefing {
        var findings: [Finding] = []

        findings += ArmyAdvisor.findings(for: campaign, now: now)
        findings += AirAdvisor.findings(for: campaign)
        findings += NavalAdvisor.findings(for: campaign)
        findings += IndustryAdvisor.findings(for: campaign)
        findings += ProductionAdvisor.findings(for: campaign)
        findings += ResearchAdvisor.findings(for: campaign)
        findings += IntelligenceAdvisor.findings(for: campaign, now: now)
        findings += DiplomacyAdvisor.findings(for: campaign)
        findings += LogisticsAdvisor.findings(for: campaign)
        findings += PlanningAdvisor.findings(for: campaign)

        // The Chief of Staff reads the whole file and reconciles it.
        let conflicts = detectConflicts(findings: findings, campaign: campaign)
        let priorities = rankPriorities(findings: findings, conflicts: conflicts)
        let status = StrategyRules.worst(findings.map(\.severity))

        var observed = 0
        var estimated = 0
        var unreadable = 0
        for province in campaign.provinces {
            switch province.provenance {
            case .observed, .derived: observed += 1
            case .estimated: estimated += 1
            case .unreadable: unreadable += 1
            }
        }
        for army in campaign.armies {
            switch army.provenance {
            case .observed, .derived: observed += 1
            case .estimated: estimated += 1
            case .unreadable: unreadable += 1
            }
        }
        for entry in campaign.research {
            switch entry.provenance {
            case .observed, .derived: observed += 1
            case .estimated: estimated += 1
            case .unreadable: unreadable += 1
            }
        }
        for entry in campaign.diplomacy {
            switch entry.provenance {
            case .observed, .derived: observed += 1
            case .estimated: estimated += 1
            case .unreadable: unreadable += 1
            }
        }
        for offer in campaign.market {
            switch offer.provenance {
            case .observed, .derived: observed += 1
            case .estimated: estimated += 1
            case .unreadable: unreadable += 1
            }
        }
        switch campaign.economy.provenance {
        case .observed, .derived: observed += 1
        case .estimated: estimated += 1
        case .unreadable: unreadable += 1
        }

        return Briefing(
            campaignID: campaign.id,
            generatedAt: now,
            findings: findings,
            conflicts: conflicts,
            priorities: priorities,
            nationalStatus: status,
            evidenceQuality: Briefing.EvidenceQuality(
                observed: observed,
                estimated: estimated,
                unreadable: unreadable
            )
        )
    }

    // MARK: Conflicts

    /// Finds places where two departments are pulling in opposite directions.
    ///
    /// The rule is deliberately narrow: a conflict is only reported when both
    /// sides are actually proposing something, because a conflict between a
    /// proposal and silence is not a conflict.
    private static func detectConflicts(findings: [Finding], campaign: Campaign) -> [Briefing.Conflict] {
        var conflicts: [Briefing.Conflict] = []

        let proposing = findings.filter { $0.proposal != nil }

        // Industry wants to spend on buildings; Production wants to spend on
        // units. Both draw on the same stock.
        let industrySpend = proposing.contains { $0.department == .industry }
        let productionSpend = proposing.contains { $0.department == .production }
        if industrySpend && productionSpend {
            let critical = findings.contains { $0.severity == .critical && $0.department == .army }
            conflicts.append(Briefing.Conflict(
                title: "Industry and Production are competing for the same resources",
                detail: "Industry proposes construction while Production proposes units. Both draw on the same stock, and starting both risks finishing neither.",
                departments: [.industry, .production],
                resolution: critical
                    ? "Army Command has a critical finding. Fund the military proposal first and defer construction until the line is stable."
                    : "Fund construction first if the round has more than ten days left; its return compounds. Fund units first if a front is already active."
            ))
        }

        // Army wants to attack; Logistics is warning about exposure.
        let armyOffensive = proposing.contains { $0.department == .army }
        let logisticsWarning = findings.contains { $0.department == .logistics && $0.severity != .sound }
        if armyOffensive && logisticsWarning {
            conflicts.append(Briefing.Conflict(
                title: "Army Command proposes movement while Logistics reports exposure",
                detail: "An offensive is being proposed at the same time as a supply or exposure warning. Advancing now widens the gap Logistics is already flagging.",
                departments: [.army, .logistics],
                resolution: "Sequence them: secure the route first, then advance. An attack that outruns its supply is a gift to the defender."
            ))
        }

        // Research wants a long investment; Army wants units now.
        let researchSpend = proposing.contains { $0.department == .research }
        if researchSpend && findings.contains(where: { $0.department == .army && $0.severity == .critical }) {
            conflicts.append(Briefing.Conflict(
                title: "Research investment against an immediate military emergency",
                detail: "Research pays back over days. The Army finding is about the next few hours.",
                departments: [.research, .army],
                resolution: "Meet the emergency with what exists. Keep research running in its slot — it costs a slot, not the units you already have."
            ))
        }

        // Air and Naval both want production buildings; only some cities can
        // host them, and the same city cannot do both at once.
        let airNeed = proposing.contains { $0.department == .air }
        let navalNeed = proposing.contains { $0.department == .naval }
        if airNeed && navalNeed {
            conflicts.append(Briefing.Conflict(
                title: "Air and Naval both need dedicated production",
                detail: "Aircraft need an Aircraft Factory; ships need a Naval Base. Both are expensive buildings and both compete with Industry upgrades.",
                departments: [.air, .naval],
                resolution: "Build the one that answers a threat you can currently see. If neither threat is confirmed, defer both."
            ))
        }

        return conflicts
    }

    // MARK: Priorities

    /// The Chief of Staff's ordered summary.
    private static func rankPriorities(findings: [Finding], conflicts: [Briefing.Conflict]) -> [String] {
        var lines: [String] = []

        let critical = findings.filter { $0.severity == .critical }
        let caution = findings.filter { $0.severity == .caution }

        if critical.isEmpty && caution.isEmpty {
            lines.append("Nothing requires your decision. The cabinet has no findings above advisory level.")
        }

        for finding in critical.prefix(3) {
            lines.append("\(finding.department.shortTitle): \(finding.title)")
        }
        for finding in caution.prefix(3) where critical.count < 3 {
            lines.append("\(finding.department.shortTitle): \(finding.title)")
        }

        if !conflicts.isEmpty {
            lines.append("\(conflicts.count) departmental conflict\(conflicts.count == 1 ? "" : "s") to resolve — see the cabinet meeting.")
        }

        return lines
    }

    // MARK: Orders

    /// Turns a briefing's proposals into orders, skipping any that duplicate an
    /// order already on file.
    ///
    /// Duplicate detection is by `dedupeKey`, which encodes the action and its
    /// target. Re-running the cabinet on unchanged intelligence therefore
    /// produces nothing new, which is what stops the inbox filling with the same
    /// advice every day.
    static func draftOrders(from briefing: Briefing,
                            existing: [Order],
                            settings: AppSettings,
                            now: Date = Date()) -> [Order] {
        // While the emergency stop is engaged the cabinet files its advice but
        // proposes nothing actionable.
        guard !settings.emergencyStopEngaged else { return [] }

        let liveKeys = Set(existing.filter { $0.status.isOpen }.map(\.dedupeKey))
        var drafted: [Order] = []

        for finding in briefing.findings {
            guard let proposal = finding.proposal else { continue }
            guard !liveKeys.contains(proposal.dedupeKey) else { continue }
            guard !drafted.contains(where: { $0.dedupeKey == proposal.dedupeKey }) else { continue }

            let expiry = now.addingTimeInterval(TimeInterval(settings.orderExpiryMinutes * 60))

            var order = Order(
                title: finding.title,
                department: finding.department,
                objective: proposal.objective,
                dedupeKey: proposal.dedupeKey,
                affectedTargets: proposal.affectedTargets,
                requiredResources: proposal.requiredResources,
                estimatedMinutes: proposal.estimatedMinutes,
                expectedBenefit: proposal.expectedBenefit,
                risk: proposal.risk,
                confidence: finding.confidence,
                reasoning: finding.detail,
                evidence: finding.evidence,
                guidedSteps: proposal.steps,
                expiresAt: expiry
            )
            order.campaignID = briefing.campaignID
            order.status = .pending
            drafted.append(order)
        }

        // Critical findings first, then the most confident. The record of what
        // the Supreme Commander has done with earlier orders reweights and
        // reorders the proposals; nothing else about them changes.
        let history = DecisionHistory(orders: existing)
        return DecisionRanking.rank(drafted, against: history)
    }
}
