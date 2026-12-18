namespace WarCabinet.Core;

/// <summary>
/// The result of running one engagement many times.
/// </summary>
/// <remarks>
/// A single battle result is a story about one possible battle. This is a
/// distribution, and the app always presents it as one — never as a guaranteed
/// victory.
/// </remarks>
public sealed class SimulationResult
{
    public required int Iterations { get; init; }
    public required int AttackerWins { get; init; }
    public required int DefenderWins { get; init; }
    public required int MutualDestruction { get; init; }

    /// <summary>Expected surviving attacker units, averaged across runs.</summary>
    public required double ExpectedAttackerSurvivors { get; init; }

    public required double ExpectedDefenderSurvivors { get; init; }

    /// <summary>The 10th and 90th percentile of attacker losses, as unit counts.</summary>
    public required double AttackerLossLow { get; init; }

    public required double AttackerLossHigh { get; init; }

    public double WinProbability => Iterations > 0 ? (double)AttackerWins / Iterations : 0;

    public double LossProbability => Iterations > 0 ? (double)DefenderWins / Iterations : 0;

    public double DrawProbability => Iterations > 0 ? (double)MutualDestruction / Iterations : 0;

    public double MedianAttackerLoss => (AttackerLossLow + AttackerLossHigh) / 2;

    /// <summary>
    /// How the result should be spoken about. Anything short of near-certainty
    /// is described as uncertain, and nothing here says "will".
    /// </summary>
    public string Verdict => WinProbability switch
    {
        >= 0.9 => "Heavily favoured",
        >= 0.7 => "Favoured",
        >= 0.45 => "Close to even",
        >= 0.2 => "Unfavourable",
        _ => "Heavily unfavourable",
    };

    public string CertaintyNote
    {
        get
        {
            if (WinProbability >= 0.9)
                return "Even a heavily favoured attack can be lost to the ±20% combat roll. Commit only what you can afford to lose.";
            if (WinProbability <= 0.2)
                return "This attack is likely to fail. If it must be made, change the conditions first: more anti-armour, better terrain, or a weaker target.";
            return "This is close enough that a few unlucky rolls decide it. Reinforce, or do not start it.";
        }
    }
}

/// <summary>Runs an engagement repeatedly with different random rolls.</summary>
public static class CombatSimulator
{
    /// <summary>Default iteration count used when the caller has no opinion.</summary>
    public const int DefaultIterations = 2000;

    /// <summary>
    /// Chooses an iteration count that respects the machine's load.
    /// </summary>
    /// <remarks>
    /// On the iPhone this responds to thermal pressure from an uncooled A13.
    /// On Windows the same idea applies to sustained CPU load: a desktop
    /// crunching thousands of battles while the game renders should back off
    /// rather than fight for the same cores.
    /// </remarks>
    public static int IterationBudget(int requested, bool respectPressure, Func<bool>? isUnderPressure = null)
    {
        if (!respectPressure) return Math.Max(100, requested);
        if (isUnderPressure?.Invoke() == true) return Math.Min(requested, 750);
        return Math.Max(100, requested);
    }

    /// <summary>
    /// Runs the engagement. The seed makes the whole run reproducible, so the
    /// same inputs always produce the same distribution.
    /// </summary>
    public static SimulationResult Run(
        Army attacker,
        Army defender,
        CombatStance stance,
        int iterations = DefaultIterations,
        ulong seed = 0x5EED,
        UnitCatalogue? catalogue = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        var count = Math.Max(1, iterations);
        var random = new SeededRandom(seed);

        var attackerWins = 0;
        var defenderWins = 0;
        var draws = 0;

        var attackerSurvivors = 0.0;
        var defenderSurvivors = 0.0;
        var attackerLosses = new List<double>(count);

        var attackerStart = attacker.TotalUnits;

        for (var iteration = 0; iteration < count; iteration++)
        {
            // A fresh seed per run, drawn from the parent generator so the whole
            // simulation is reproducible from one number.
            var runSeed = random.Next();

            var result = CombatEngine.Resolve(attacker, defender, stance, runSeed, 400, catalogue);

            if (result.AttackerWon)
            {
                attackerWins++;
            }
            else if (result.DefenderBefore.TotalUnits > 0 && result.AttackerBefore.TotalUnits > 0
                     && result.AttackerAfter.IsDestroyed && result.DefenderAfter.IsDestroyed)
            {
                draws++;
            }
            else if (result.AttackerAfter.IsDestroyed)
            {
                defenderWins++;
            }
            else if (result.DefenderAfter.IsDestroyed)
            {
                attackerWins++;
            }
            else
            {
                // Neither destroyed within the round cap: the defender held.
                defenderWins++;
            }

            attackerSurvivors += result.AttackerAfter.TotalUnits;
            defenderSurvivors += result.DefenderAfter.TotalUnits;
            attackerLosses.Add(attackerStart - result.AttackerAfter.TotalUnits);
        }

        attackerLosses.Sort();

        var lowIndex = Math.Min(attackerLosses.Count - 1, (int)(attackerLosses.Count * 0.1));
        var highIndex = Math.Min(attackerLosses.Count - 1, (int)(attackerLosses.Count * 0.9));

        return new SimulationResult
        {
            Iterations = count,
            AttackerWins = attackerWins,
            DefenderWins = defenderWins,
            MutualDestruction = draws,
            ExpectedAttackerSurvivors = attackerSurvivors / count,
            ExpectedDefenderSurvivors = defenderSurvivors / count,
            AttackerLossLow = attackerLosses[Math.Max(0, lowIndex)],
            AttackerLossHigh = attackerLosses[Math.Max(0, highIndex)],
        };
    }

    /// <summary>
    /// The seed every comparison uses. It is the same for every candidate, so
    /// the ranks follow the compositions rather than the rolls, and the same
    /// comparison can be re-run to reproduce every figure exactly.
    /// </summary>
    public const ulong ComparisonSeed = 0x5EED;

    /// <summary>
    /// Compares several candidate army compositions against the same defender.
    /// This is what the Army General uses to answer "what should I bring",
    /// rather than only "will this win". Every candidate is simulated with the
    /// same iterations and from the same seed, so a comparison can be audited.
    /// </summary>
    public static IReadOnlyList<(Army Army, SimulationResult Result)> CompareCompositions(
        IReadOnlyList<Army> candidates,
        Army defender,
        CombatStance stance,
        int iterations = 400,
        ulong seed = ComparisonSeed,
        UnitCatalogue? catalogue = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        return candidates
            .Select(candidate => (
                Army: candidate,
                Result: Run(candidate, defender, stance, iterations, seed, catalogue)))
            .OrderByDescending(pair => pair.Result.WinProbability)
            .ToArray();
    }
}
