import Foundation

/// A round at a glance: the decisions taken, how accurate the departments
/// have been, the orders still open, the provinces that need attention, and
/// the latest briefing.
///
/// The digest is read-only. It is computed from the round, its orders and
/// the latest briefing already on hand, changes nothing, and invents no
/// figure: where something is absent it is reported absent.
struct CampaignDigest {

    /// Decisions taken: orders approved — including those in progress or
    /// completed — orders rejected, and orders failed.
    var approved: Int
    var rejected: Int
    var failed: Int

    /// Departments with decisions on file, ranked from the most accurate to
    /// the least.
    var departments: [DepartmentAccuracy]

    /// Orders still open, in the order the Order Centre holds them.
    var openOrders: [Order]

    /// Owned provinces below the morale watch line, worst first.
    var provincesNeedingAttention: [ProvinceRecord]

    /// The latest briefing, when the cabinet has met.
    var briefing: Briefing?

    /// When intelligence was last collected, as the round records it.
    var lastCollection: Date?

    /// When the cabinet last met, from the latest briefing.
    var lastBriefing: Date?

    /// One department's record, as the decisions on file show it.
    struct DepartmentAccuracy: Identifiable, Hashable {
        var department: Department
        /// How many of the department's decided orders were approved.
        var approved: Int
        /// Decided orders the department proposed in all — approvals,
        /// rejections and failures. Pending and expired orders are not
        /// decisions and count neither way.
        var total: Int

        var id: Department { department }

        /// The share of decided advice that was taken, 0...1. Zero when
        /// nothing has been decided.
        var accuracy: Double {
            total > 0 ? Double(approved) / Double(total) : 0
        }

        /// How the digest reads the figure: 70% or better is sound, below
        /// 40% is critical, and the range between is caution.
        var status: OperationalStatus {
            if accuracy >= 0.7 { return .sound }
            if accuracy >= 0.4 { return .caution }
            return .critical
        }
    }

    /// The digest for one round, read from the campaign, its orders and the
    /// latest briefing already on hand.
    static func build(campaign: Campaign,
                      orders: [Order],
                      briefing: Briefing?) -> CampaignDigest {
        var approved = 0
        var rejected = 0
        var failed = 0
        for order in orders {
            switch order.status {
            case .approved, .inProgress, .completed: approved += 1
            case .rejected: rejected += 1
            case .failed: failed += 1
            default: break
            }
        }

        // A department's accuracy is the share of its decided orders that
        // were approved, read from the same history the ranking reads, so
        // the digest and the ranking never disagree about the record.
        let history = DecisionHistory(orders: orders)
        var departments: [DepartmentAccuracy] = []
        for department in Department.allCases {
            let tally = history.tally(for: department)
            guard tally.total > 0 else { continue }
            departments.append(DepartmentAccuracy(
                department: department,
                approved: tally.approved,
                total: tally.total
            ))
        }
        let order = departmentOrder
        departments.sort { lhs, rhs in
            if lhs.accuracy != rhs.accuracy { return lhs.accuracy > rhs.accuracy }
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            return order(lhs.department) < order(rhs.department)
        }

        let attention = campaign.ownedProvinces
            .filter { $0.morale < StrategyRules.watchMorale }
            .sorted { $0.morale < $1.morale }

        return CampaignDigest(
            approved: approved,
            rejected: rejected,
            failed: failed,
            departments: departments,
            openOrders: orders.filter { $0.status.isOpen },
            provincesNeedingAttention: attention,
            briefing: briefing,
            lastCollection: campaign.lastCollection?.endedAt,
            lastBriefing: briefing?.generatedAt
        )
    }

    /// A department's place in the cabinet's own order, so equal accuracy
    /// ranks the same way every time.
    private static let departmentOrder: (Department) -> Int = { department in
        Department.allCases.firstIndex(of: department) ?? Department.allCases.count
    }
}
