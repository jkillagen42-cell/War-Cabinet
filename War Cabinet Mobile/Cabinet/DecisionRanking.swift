import Foundation

// MARK: - History

/// What the Supreme Commander has done with the cabinet's past advice.
///
/// Built from the orders kept in the campaign store. Only decided orders
/// count: an order still pending is not a decision, and one that expired was
/// never answered. Recorded outcomes are tallied separately, from completed
/// orders only, and are never treated as observations.
struct DecisionHistory {

    /// How many times advice was taken and how many times it was not.
    struct Tally: Hashable {
        var approved = 0
        var rejected = 0

        var total: Int { approved + rejected }

        /// Net decisions, from -rejected to +approved.
        var balance: Int { approved - rejected }

        mutating func add(approved: Bool) {
            if approved { self.approved += 1 } else { rejected += 1 }
        }
    }

    /// How many recorded outcomes arrived and how many missed.
    ///
    /// Only completed advice carries an outcome that weighs: an order with
    /// no recorded outcome, or one recorded as unknown, counts neither way.
    struct OutcomeTally: Hashable {
        var achieved = 0
        var missed = 0

        var total: Int { achieved + missed }

        /// Net outcomes, from -missed to +achieved.
        var balance: Int { achieved - missed }

        mutating func add(achieved: Bool) {
            if achieved { self.achieved += 1 } else { missed += 1 }
        }
    }

    /// Decisions on the same action against the same target, by `dedupeKey`.
    private var actions: [String: Tally] = [:]

    /// Decisions across each department's advice.
    private var departments: [Department: Tally] = [:]

    /// Recorded outcomes on completed advice, by department.
    private var outcomeTallies: [Department: OutcomeTally] = [:]

    /// Reads the history from a campaign's orders.
    ///
    /// Approved, in-progress and completed orders are advice that was taken:
    /// the last two only follow an approval. Rejected and failed are advice
    /// that was not. Pending, awaiting-information and expired orders are
    /// not decisions and do not count. An approved order that is still open
    /// suppresses any new proposal for the same action by dedupe anyway, so
    /// the approvals that rank new proposals are the ones already carried
    /// out.
    ///
    /// A recorded outcome weighs only on a completed order: an order with no
    /// recorded outcome, or one recorded as unknown, counts neither way.
    init(orders: [Order]) {
        for order in orders {
            let approved: Bool
            switch order.status {
            case .approved, .inProgress, .completed: approved = true
            case .rejected, .failed: approved = false
            default: continue
            }
            actions[order.dedupeKey, default: Tally()].add(approved: approved)
            departments[order.department, default: Tally()].add(approved: approved)

            guard order.status == .completed else { continue }
            switch order.outcome {
            case .achieved: outcomeTallies[order.department, default: OutcomeTally()].add(achieved: true)
            case .notAchieved: outcomeTallies[order.department, default: OutcomeTally()].add(achieved: false)
            case .unknown, nil: break
            }
        }
    }

    var isEmpty: Bool { actions.isEmpty && departments.isEmpty && outcomeTallies.isEmpty }

    func tally(forAction key: String) -> Tally { actions[key] ?? Tally() }

    func tally(for department: Department) -> Tally { departments[department] ?? Tally() }

    /// The recorded outcomes on a department's completed advice.
    func outcomeTally(for department: Department) -> OutcomeTally {
        outcomeTallies[department] ?? OutcomeTally()
    }
}

// MARK: - Ranking

/// Reweights the cabinet's proposals from the Supreme Commander's decisions.
///
/// The ranking changes two things only — the order proposals are presented
/// in, and the confidence shown for each. It never changes an observation,
/// never edits the evidence beneath a proposal, and never touches the combat
/// rules the engine implements: a proposal rejected before can still be right
/// on new intelligence, it only ranks lower.
///
/// An action rejected more often than it was approved ranks below one that
/// was approved, and a department whose advice has been taken more often
/// than not is weighted above one whose advice has been turned down. A
/// department whose completed advice is recorded as achieved is weighted
/// above one whose advice missed; an order with no recorded outcome, or one
/// recorded as unknown, counts neither way.
enum DecisionRanking {

    /// The confidence an action's record moves per net decision — one more
    /// approval than rejection, or the reverse.
    static let actionStep: Double = 0.05

    /// The most the action record alone can move a proposal.
    static let actionLimit: Double = 0.15

    /// The most a department's record alone can move a proposal.
    static let departmentLimit: Double = 0.10

    /// The most a department's recorded outcomes alone can move a proposal.
    static let outcomeLimit: Double = 0.10

    /// The adjustment made to one proposal's confidence.
    static func adjustment(forAction key: String,
                           department: Department,
                           history: DecisionHistory) -> Double {
        let action = history.tally(forAction: key)
        let actionPart = max(-actionLimit, min(actionLimit, Double(action.balance) * actionStep))

        let departmentTally = history.tally(for: department)
        var departmentPart = 0.0
        if departmentTally.total > 0 {
            let accuracy = Double(departmentTally.balance) / Double(departmentTally.total)
            departmentPart = accuracy * departmentLimit
        }

        // Completed advice recorded as achieved weighs above advice recorded
        // as missed. Unknown outcomes, and orders with none recorded, count
        // neither way.
        let outcomes = history.outcomeTally(for: department)
        if outcomes.total > 0 {
            let delivered = Double(outcomes.balance) / Double(outcomes.total)
            departmentPart += delivered * outcomeLimit
        }

        return actionPart + departmentPart
    }

    /// The confidence a proposal carries once the history is applied.
    ///
    /// Clamped to 0...1 like every confidence, and rounded to three places;
    /// nothing else about the proposal is touched.
    static func confidence(_ proposed: Double,
                           forAction key: String,
                           department: Department,
                           history: DecisionHistory) -> Double {
        guard !history.isEmpty else { return proposed }
        let adjusted = proposed + adjustment(forAction: key, department: department, history: history)
        return max(0, min(1, (adjusted * 1000).rounded() / 1000))
    }

    /// Reweights drafted orders and ranks them.
    ///
    /// The political rank is unchanged — a pending critical finding still
    /// comes first — and within it the more confident proposal comes first.
    /// Ties keep the cabinet's own order, by position, so the ranking is
    /// reproducible.
    static func rank(_ drafted: [Order], against history: DecisionHistory) -> [Order] {
        var adjusted = drafted
        if !history.isEmpty {
            for index in adjusted.indices {
                let order = adjusted[index]
                adjusted[index].confidence = confidence(
                    order.confidence,
                    forAction: order.dedupeKey,
                    department: order.department,
                    history: history
                )
            }
        }

        return adjusted.enumerated().sorted { lhs, rhs in
            if lhs.element.status != rhs.element.status {
                return lhs.element.status == .pending
            }
            if lhs.element.confidence != rhs.element.confidence {
                return lhs.element.confidence > rhs.element.confidence
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
