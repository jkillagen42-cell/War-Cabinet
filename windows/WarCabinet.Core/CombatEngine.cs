namespace WarCabinet.Core;

/// <summary>The state of one army after a round, and what it lost.</summary>
public sealed class ArmyState
{
    public ArmyState(double[] hitpoints, int[] counts, double[] maxHitpoints)
    {
        Hitpoints = hitpoints;
        Counts = counts;
        MaxHitpoints = maxHitpoints;
    }

    /// <summary>Remaining hitpoints per unit type, in the army's unit order.</summary>
    public double[] Hitpoints { get; }

    public int[] Counts { get; }

    public double[] MaxHitpoints { get; }

    public int TotalUnits => Counts.Sum();

    public bool IsDestroyed => TotalUnits == 0;

    /// <summary>Mean health across surviving units, for display.</summary>
    public double HealthFraction
    {
        get
        {
            var current = 0.0;
            var maximum = 0.0;
            for (var index = 0; index < Counts.Length; index++)
            {
                if (Counts[index] <= 0) continue;
                current += Hitpoints[index];
                maximum += MaxHitpoints[index];
            }
            return maximum > 0 ? current / maximum : 0;
        }
    }

    public ArmyState Clone() => new((double[])Hitpoints.Clone(), (int[])Counts.Clone(), (double[])MaxHitpoints.Clone());
}

/// <summary>One exchange of damage.</summary>
public readonly record struct CombatRound(double AttackDamage, double DefenseDamage, double RandomFactor);

/// <summary>The full trace of a battle, which the UI charts and the advisors cite.</summary>
public sealed class BattleResult
{
    public required IReadOnlyList<CombatRound> Rounds { get; init; }
    public required ArmyState AttackerBefore { get; init; }
    public required ArmyState DefenderBefore { get; init; }
    public required ArmyState AttackerAfter { get; init; }
    public required ArmyState DefenderAfter { get; init; }
    public required bool AttackerWon { get; init; }
    public required int ExchangeCount { get; init; }

    /// <summary>Game-time length of the battle in minutes.</summary>
    public required double DurationMinutes { get; init; }

    public IReadOnlyList<int> AttackerLosses =>
        AttackerBefore.Counts.Zip(AttackerAfter.Counts, (before, after) => Math.Max(0, before - after)).ToArray();

    public IReadOnlyList<int> DefenderLosses =>
        DefenderBefore.Counts.Zip(DefenderAfter.Counts, (before, after) => Math.Max(0, before - after)).ToArray();
}

/// <summary>
/// A documented, versioned implementation of Call of War's combat resolution.
/// </summary>
/// <remarks>
/// Every step is traceable to the game's published rules
/// (wiki.callofwar.com/wiki/COMBAT). The sequence per round is:
///
/// 1. Sum damage potential for each army against each armour class.
/// 2. Apply a random factor of -20% to +20%, rolled fresh each round.
/// 3. Reduce by the army's damage efficiency (health and the ten-unit rule).
/// 4. Apply the receiving army's protection: fortifications and core defence.
/// 5. Distribute the damage across the target's armour classes by composition.
/// 6. Within a class, distribute by unit-type share; apply to hitpoints.
/// 7. Destroy units whose share of the damage exceeds their remaining hitpoints.
///
/// The engine is deterministic given a seed, so a result can be re-run and
/// audited. This is a port of CombatEngine.swift; the two must stay in step,
/// which shared/parity-corpus.json enforces.
/// </remarks>
public static class CombatEngine
{
    /// <summary>Bumped whenever the rules encoded here change.</summary>
    public const string RulesVersion = "cow-1.0";

    /// <summary>
    /// Damage dropped below this value never destroys a unit, which keeps the
    /// loop from stalling on microscopic remaining damage.
    /// </summary>
    private const double MinimumDamage = 0.0001;

    public static BattleResult Resolve(
        Army attacker,
        Army defender,
        CombatStance stance,
        ulong seed = 0,
        int maxRounds = 400,
        UnitCatalogue? catalogue = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        var random = new SeededRandom(seed);

        var attackerState = InitialState(attacker, catalogue);
        var defenderState = InitialState(defender, catalogue);

        var attackerBefore = attackerState.Clone();
        var defenderBefore = defenderState.Clone();
        var rounds = new List<CombatRound>();

        var exchanges = 0;
        while (exchanges < maxRounds && !attackerState.IsDestroyed && !defenderState.IsDestroyed)
        {
            var attackerArmy = WithState(attacker, attackerState);
            var defenderArmy = WithState(defender, defenderState);

            var attackerPotential = DamageCalculator.Potential(attackerArmy, catalogue);
            var defenderPotential = DamageCalculator.Potential(defenderArmy, catalogue);

            // Each side's outgoing damage is weighted by the *opponent's* current
            // composition, so the state and the army must belong to the same
            // side: the attacker's potential is weighted by the defender's
            // composition, and the defender's by the attacker's. Pairing the
            // attacker's state with the defender's army (or vice versa) reads
            // counts from one army against another army's unit list, which
            // happens to agree while both sides are at full strength and then
            // silently diverges once their losses differ.
            var attackerComposition = Composition(defenderState, defender, catalogue);
            var defenderComposition = Composition(attackerState, attacker, catalogue);

            // Damage each side deals, summed across the classes it actually faces.
            var attackerOut = OffensiveDamage(attackerPotential, attackerComposition, stance.DamageMultiplier());
            var defenderOut = DefensiveDamage(defenderPotential, defenderComposition, stance);

            // Random factor, one per side per round.
            var attackerRoll = random.DoubleIn(-0.2, 0.2);
            var defenderRoll = random.DoubleIn(-0.2, 0.2);

            var attackDamage = attackerOut * (1 + attackerRoll);
            var defenseDamage = defenderOut * (1 + defenderRoll);

            // Protection: fortifications and core province defence reduce incoming
            // damage. Air strikes land after the defender's damage is applied.
            var attackerProtection = Protection(attacker);
            var defenderProtection = Protection(defender);

            switch (stance)
            {
                case CombatStance.Mutual:
                    attackDamage *= 1 - defenderProtection;
                    defenseDamage *= 1 - attackerProtection;
                    ApplyDamage(attackDamage, defenderState, defender, catalogue);
                    ApplyDamage(defenseDamage, attackerState, attacker, catalogue);
                    break;

                case CombatStance.AttackerOnly:
                    attackDamage *= 1 - defenderProtection;
                    ApplyDamage(attackDamage, defenderState, defender, catalogue);
                    defenseDamage *= 1 - attackerProtection;
                    ApplyDamage(defenseDamage, attackerState, attacker, catalogue);
                    break;

                case CombatStance.AirAttack:
                    // The defender strikes first, so the aircraft can lose efficiency
                    // before it delivers its own damage.
                    defenseDamage *= 1 - attackerProtection;
                    ApplyDamage(defenseDamage, attackerState, attacker, catalogue);
                    attackDamage *= 1 - defenderProtection;
                    ApplyDamage(attackDamage, defenderState, defender, catalogue);
                    break;

                case CombatStance.AirPatrol:
                    attackDamage *= 1 - defenderProtection;
                    defenseDamage *= 1 - attackerProtection;
                    ApplyDamage(attackDamage, defenderState, defender, catalogue);
                    ApplyDamage(defenseDamage, attackerState, attacker, catalogue);
                    break;

                default:
                    throw new ArgumentOutOfRangeException(nameof(stance));
            }

            rounds.Add(new CombatRound(attackDamage, defenseDamage, attackerRoll));
            exchanges++;
        }

        return new BattleResult
        {
            Rounds = rounds,
            AttackerBefore = attackerBefore,
            DefenderBefore = defenderBefore,
            AttackerAfter = attackerState,
            DefenderAfter = defenderState,
            AttackerWon = defenderState.IsDestroyed && !attackerState.IsDestroyed,
            ExchangeCount = exchanges,
            DurationMinutes = exchanges * stance.IntervalMinutes(),
        };
    }

    private static double Protection(Army army)
    {
        var core = army.InCoreProvince ? 0.15 : 0.0;
        // Fortification and core defence stack additively, capped below certainty.
        return Math.Min(0.95, core + army.FortificationReduction);
    }

    /// <summary>
    /// Damage dealt by an army attacking, summed over the target's armour
    /// classes, weighted by each class's share of the target.
    /// </summary>
    /// <remarks>
    /// The classes are summed in the fixed ArmorClassInfo.All order, never by
    /// iterating the composition dictionary. Dictionary iteration order differs
    /// between Swift and .NET, and floating-point addition is not associative:
    /// summing a composition in two different orders gives results that differ
    /// in the last bits, which is enough to move a unit-destruction threshold by
    /// one round and make the same battle end differently on the two platforms.
    /// </remarks>
    private static double OffensiveDamage(
        DamagePotential potential,
        Dictionary<ArmorClass, double> targetComposition,
        double stanceMultiplier)
    {
        var total = 0.0;
        foreach (var armor in ArmorClassInfo.All)
        {
            if (!targetComposition.TryGetValue(armor, out var share) || share <= 0) continue;
            total += potential.AttackAgainst(armor) * share;
        }
        // An army facing no fielded class still deals its unarmored damage.
        if (total == 0) total = potential.AttackAgainst(ArmorClass.Unarmored);
        return total * stanceMultiplier;
    }

    /// <summary>Damage dealt by an army defending.</summary>
    /// <remarks>Fixed class order, for the reason given on OffensiveDamage.</remarks>
    private static double DefensiveDamage(
        DamagePotential potential,
        Dictionary<ArmorClass, double> targetComposition,
        CombatStance stance)
    {
        var total = 0.0;
        foreach (var armor in ArmorClassInfo.All)
        {
            if (!targetComposition.TryGetValue(armor, out var share) || share <= 0) continue;
            total += potential.DefenseAgainst(armor) * share;
        }
        if (total == 0) total = potential.DefenseAgainst(ArmorClass.Unarmored);
        return total * stance.DamageMultiplier();
    }

    /// <summary>
    /// The share of an army's units in each armour class — the composition used
    /// to distribute incoming damage.
    /// </summary>
    public static Dictionary<ArmorClass, double> Composition(
        ArmyState state,
        Army army,
        UnitCatalogue? catalogue = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        var counts = new Dictionary<ArmorClass, int>();
        var total = 0;

        for (var index = 0; index < army.Units.Count && index < state.Counts.Length; index++)
        {
            var remaining = state.Counts[index];
            if (remaining <= 0) continue;
            var entry = army.Units[index];
            var record = catalogue.Resolve(entry.Unit, entry.Level, army.Doctrine).RecordOrNull;
            if (record is null) continue;
            counts[record.ArmorClass] = counts.GetValueOrDefault(record.ArmorClass) + remaining;
            total += remaining;
        }

        if (total == 0) return [];
        return counts.ToDictionary(pair => pair.Key, pair => (double)pair.Value / total);
    }

    /// <summary>
    /// Applies damage to an army, distributing it by armour class then by unit
    /// type within that class, and destroying units that lose their hitpoints.
    /// </summary>
    /// <remarks>
    /// Classes are walked in the fixed ArmorClassInfo.All order. Each class is
    /// damaged independently, so the order does not change any single class's
    /// arithmetic — but it does make the sequence of mutations identical on both
    /// platforms, which keeps the result reproducible when read back.
    /// </remarks>
    public static void ApplyDamage(
        double damage,
        ArmyState state,
        Army army,
        UnitCatalogue? catalogue = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        if (damage <= MinimumDamage) return;

        var composition = Composition(state, army, catalogue);
        if (composition.Count == 0) return;

        foreach (var armor in ArmorClassInfo.All)
        {
            if (!composition.TryGetValue(armor, out var share)) continue;
            var classDamage = damage * share;
            if (classDamage <= MinimumDamage) continue;

            // Indices of this armour class within the army.
            var members = new List<(int Index, int Count)>();
            for (var index = 0; index < army.Units.Count && index < state.Counts.Length; index++)
            {
                if (state.Counts[index] <= 0) continue;
                var entry = army.Units[index];
                var record = catalogue.Resolve(entry.Unit, entry.Level, army.Doctrine).RecordOrNull;
                if (record is null || record.ArmorClass != armor) continue;
                members.Add((index, state.Counts[index]));
            }
            if (members.Count == 0) continue;

            var totalInClass = members.Sum(member => member.Count);
            if (totalInClass <= 0) continue;

            foreach (var member in members)
            {
                var unitDamage = classDamage * ((double)member.Count / totalInClass);

                // Damage is spread evenly across units of the type.
                state.Hitpoints[member.Index] -= unitDamage;

                // Units are destroyed only once the type as a whole falls below
                // half its hitpoints, and then only as many as the damage allows.
                var maximum = state.MaxHitpoints[member.Index];
                var threshold = maximum * 0.5;
                var current = state.Hitpoints[member.Index];
                if (current >= threshold || maximum <= 0) continue;

                var perUnitRemaining = current / state.Counts[member.Index];
                if (perUnitRemaining <= 0)
                {
                    var perUnitMax = maximum / state.Counts[member.Index];
                    var lost = Math.Min(
                        state.Counts[member.Index],
                        (int)Math.Ceiling(-current / perUnitMax));
                    state.Counts[member.Index] -= lost;
                    state.Hitpoints[member.Index] = Math.Max(0, current);
                    if (state.Counts[member.Index] <= 0)
                    {
                        state.Counts[member.Index] = 0;
                        state.Hitpoints[member.Index] = 0;
                    }
                }
            }
        }
    }

    /// <summary>Initial hitpoint totals per unit type.</summary>
    public static ArmyState InitialState(Army army, UnitCatalogue? catalogue = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        var hitpoints = new double[army.Units.Count];
        var counts = new int[army.Units.Count];
        var maxHitpoints = new double[army.Units.Count];

        for (var index = 0; index < army.Units.Count; index++)
        {
            var entry = army.Units[index];
            var record = catalogue.Resolve(entry.Unit, entry.Level, army.Doctrine).RecordOrNull;
            var perUnit = record?.Hitpoints ?? 1;
            hitpoints[index] = perUnit * entry.Count * entry.HealthFraction;
            maxHitpoints[index] = perUnit * entry.Count;
            counts[index] = entry.Count;
        }
        return new ArmyState(hitpoints, counts, maxHitpoints);
    }

    /// <summary>
    /// Rebuilds an army carrying the current health of each unit type, so the
    /// next round's damage efficiency reflects losses.
    /// </summary>
    public static Army WithState(Army army, ArmyState state)
    {
        var units = new List<ArmyUnit>(army.Units.Count);
        for (var index = 0; index < army.Units.Count; index++)
        {
            var entry = army.Units[index];
            if (index >= state.Counts.Length || index >= state.Hitpoints.Length)
            {
                units.Add(entry);
                continue;
            }
            var maximum = state.MaxHitpoints[index];
            var health = maximum > 0
                ? Math.Max(0, Math.Min(1, state.Hitpoints[index] / maximum))
                : 0;
            units.Add(entry with { Count = state.Counts[index], HealthFraction = health });
        }
        return new Army(
            army.Name,
            army.Doctrine,
            units,
            army.Terrain,
            army.InCoreProvince,
            army.FortificationReduction);
    }
}

/// <summary>
/// Holds the catalogue loaded at startup, so callers that take an optional
/// catalogue can fall back to the shared one — mirroring Swift's
/// <c>UnitCatalogue.shared</c> default argument.
/// </summary>
public static class UnitCatalogueRegistry
{
    private static UnitCatalogue? _shared;

    public static UnitCatalogue Shared
    {
        get => _shared ?? throw new InvalidOperationException(
            "No catalogue has been loaded. Call UnitCatalogueRegistry.Initialise first.");
        set => _shared = value;
    }

    public static bool IsInitialised => _shared is not null;

    public static void Initialise(string cataloguePath)
    {
        _shared = UnitCatalogue.FromFile(cataloguePath);
    }

    public static void Initialise(UnitCatalogue catalogue)
    {
        _shared = catalogue;
    }
}
