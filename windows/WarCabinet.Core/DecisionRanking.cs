namespace WarCabinet.Core;

/// <summary>
/// What the Supreme Commander has done with the cabinet's past advice.
/// </summary>
/// <remarks>
/// Built from the orders kept in the campaign store. Only decided orders
/// count: an order still pending is not a decision, and one that expired was
/// never answered. Recorded outcomes are tallied separately, from completed
/// orders only, and are never treated as observations. Mirrors
/// DecisionHistory in DecisionRanking.swift.
/// </remarks>
public sealed class DecisionHistory
{
    public sealed class Tally
    {
        public int Approved { get; set; }
        public int Rejected { get; set; }

        public int Total => Approved + Rejected;

        /// <summary>Net decisions, from -rejected to +approved.</summary>
        public int Balance => Approved - Rejected;

        public void Add(bool approved)
        {
            if (approved) Approved++;
            else Rejected++;
        }
    }

    /// <summary>How many recorded outcomes arrived and how many missed.</summary>
    /// <remarks>
    /// Only completed advice carries an outcome that weighs: an order with no
    /// recorded outcome, or one recorded as unknown, counts neither way.
    /// </remarks>
    public sealed class OutcomeTally
    {
        public int Achieved { get; set; }
        public int Missed { get; set; }

        public int Total => Achieved + Missed;

        /// <summary>Net outcomes, from -missed to +achieved.</summary>
        public int Balance => Achieved - Missed;

        public void Add(bool achieved)
        {
            if (achieved) Achieved++;
            else Missed++;
        }
    }

    private readonly Dictionary<string, Tally> _actions = new(StringComparer.Ordinal);
    private readonly Dictionary<Department, Tally> _departments = [];
    private readonly Dictionary<Department, OutcomeTally> _outcomes = [];

    /// <summary>Reads the history from a campaign's orders.</summary>
    /// <remarks>
    /// Approved, in-progress and completed orders are advice that was taken:
    /// the last two only follow an approval. Rejected and failed are advice
    /// that was not. Pending, awaiting-information and expired orders are not
    /// decisions and do not count.
    ///
    /// A recorded outcome weighs only on a completed order: an order with no
    /// recorded outcome, or one recorded as unknown, counts neither way.
    /// </remarks>
    public DecisionHistory(IEnumerable<Order> orders)
    {
        foreach (var order in orders)
        {
            bool approved;
            switch (order.Status)
            {
                case OrderStatus.Approved:
                case OrderStatus.InProgress:
                case OrderStatus.Completed:
                    approved = true;
                    break;
                case OrderStatus.Rejected:
                case OrderStatus.Failed:
                    approved = false;
                    break;
                default:
                    continue;
            }

            if (!_actions.TryGetValue(order.DedupeKey, out var action))
                _actions[order.DedupeKey] = action = new Tally();
            action.Add(approved);

            if (!_departments.TryGetValue(order.Department, out var department))
                _departments[order.Department] = department = new Tally();
            department.Add(approved);

            if (order.Status != OrderStatus.Completed) continue;
            switch (order.Outcome)
            {
                case OrderOutcome.Achieved:
                    if (!_outcomes.TryGetValue(order.Department, out var achieved))
                        _outcomes[order.Department] = achieved = new OutcomeTally();
                    achieved.Add(true);
                    break;
                case OrderOutcome.NotAchieved:
                    if (!_outcomes.TryGetValue(order.Department, out var missed))
                        _outcomes[order.Department] = missed = new OutcomeTally();
                    missed.Add(false);
                    break;
            }
        }
    }

    public bool IsEmpty => _actions.Count == 0 && _departments.Count == 0 && _outcomes.Count == 0;

    public Tally TallyForAction(string key) =>
        _actions.TryGetValue(key, out var tally) ? tally : new Tally();

    public Tally TallyForDepartment(Department department) =>
        _departments.TryGetValue(department, out var tally) ? tally : new Tally();

    /// <summary>The recorded outcomes on a department's completed advice.</summary>
    public OutcomeTally OutcomesFor(Department department) =>
        _outcomes.TryGetValue(department, out var tally) ? tally : new OutcomeTally();
}

/// <summary>
/// Reweights the cabinet's proposals from the Supreme Commander's decisions.
/// </summary>
/// <remarks>
/// The ranking changes two things only — the order proposals are presented
/// in, and the confidence shown for each. It never changes an observation,
/// never edits the evidence beneath a proposal, and never touches the combat
/// rules the engine implements. A department whose completed advice is
/// recorded as achieved is weighted above one whose advice missed; an order
/// with no recorded outcome, or one recorded as unknown, counts neither way.
/// Mirrors DecisionRanking in DecisionRanking.swift.
/// </remarks>
public static class DecisionRanking
{
    /// <summary>
    /// The confidence an action's record moves per net decision — one more
    /// approval than rejection, or the reverse.
    /// </summary>
    public const double ActionStep = 0.05;

    /// <summary>The most the action record alone can move a proposal.</summary>
    public const double ActionLimit = 0.15;

    /// <summary>The most a department's record alone can move a proposal.</summary>
    public const double DepartmentLimit = 0.10;

    /// <summary>The most a department's recorded outcomes alone can move a proposal.</summary>
    public const double OutcomeLimit = 0.10;

    public static double Adjustment(string action, Department department, DecisionHistory history)
    {
        var actionTally = history.TallyForAction(action);
        var actionPart = Math.Clamp(actionTally.Balance * ActionStep, -ActionLimit, ActionLimit);

        var departmentTally = history.TallyForDepartment(department);
        var departmentPart = 0.0;
        if (departmentTally.Total > 0)
        {
            var accuracy = (double)departmentTally.Balance / departmentTally.Total;
            departmentPart = accuracy * DepartmentLimit;
        }

        // Completed advice recorded as achieved weighs above advice recorded
        // as missed. Unknown outcomes, and orders with none recorded, count
        // neither way.
        var outcomes = history.OutcomesFor(department);
        if (outcomes.Total > 0)
        {
            var delivered = (double)outcomes.Balance / outcomes.Total;
            departmentPart += delivered * OutcomeLimit;
        }

        return actionPart + departmentPart;
    }

    public static double Confidence(
        double proposed,
        string action,
        Department department,
        DecisionHistory history)
    {
        if (history.IsEmpty) return proposed;
        var adjusted = proposed + Adjustment(action, department, history);
        return Math.Clamp(Math.Round(adjusted * 1000) / 1000, 0, 1);
    }

    /// <summary>Reweights drafted orders and ranks them.</summary>
    public static List<Order> Rank(IReadOnlyList<Order> drafted, DecisionHistory history)
    {
        if (history.IsEmpty)
            return drafted.OrderByDescending(order => order.Confidence).ToList();

        foreach (var order in drafted)
        {
            order.Confidence = Confidence(order.Confidence, order.DedupeKey, order.Department, history);
        }

        // Ties keep the cabinet's own order, by position, so the ranking is
        // reproducible.
        return drafted
            .Select((order, index) => (order, index))
            .OrderByDescending(pair => pair.order.Confidence)
            .ThenBy(pair => pair.index)
            .Select(pair => pair.order)
            .ToList();
    }
}
