namespace WarCabinet.Core;

/// <summary>One unit type present in an army, with how many and how healthy.</summary>
public sealed record ArmyUnit(string Unit, int Level, int Count, double HealthFraction = 1.0)
{
    /// <summary>
    /// Current hitpoints as a fraction of maximum, 0...1. The game lowers damage
    /// efficiency as hitpoints fall, so this matters as much as the count.
    /// </summary>
    public double HealthFraction { get; init; } =
        Math.Clamp(HealthFraction, 0, 1);

    public Guid Id { get; init; } = Guid.Empty;
}

/// <summary>An army as the combat engine sees it.</summary>
public sealed class Army
{
    public Army(
        string name,
        Doctrine doctrine,
        IReadOnlyList<ArmyUnit> units,
        Terrain terrain = Terrain.Plains,
        bool inCoreProvince = false,
        double fortificationReduction = 0)
    {
        Name = name;
        Doctrine = doctrine;
        Units = units;
        Terrain = terrain;
        InCoreProvince = inCoreProvince;
        FortificationReduction = Math.Clamp(fortificationReduction, 0, 0.95);
    }

    public string Name { get; }
    public Doctrine Doctrine { get; }
    public IReadOnlyList<ArmyUnit> Units { get; }
    public Terrain Terrain { get; }

    /// <summary>A core province of the army's own nation grants +15% damage potential and +15% damage reduction.</summary>
    public bool InCoreProvince { get; }

    /// <summary>Fortification or bunker damage reduction at the province centre, 0...1.</summary>
    public double FortificationReduction { get; }

    public int TotalUnits => Units.Sum(unit => unit.Count);

    public bool IsEmpty => TotalUnits == 0;
}

/// <summary>
/// How the battle is joined. The game applies different damage orderings to
/// each, and the difference is large enough that conflating them would produce
/// wrong advice.
/// </summary>
public enum CombatStance
{
    /// <summary>Both armies attack each other: two combat cycles run at once.</summary>
    Mutual,

    /// <summary>The attacker attacks; the defender only returns defensive damage.</summary>
    AttackerOnly,

    /// <summary>Aircraft attacking land or sea: the defender's damage lands first.</summary>
    AirAttack,

    /// <summary>Aircraft patrolling: half damage every 15 minutes instead of 30.</summary>
    AirPatrol,
}

public static class CombatStanceInfo
{
    public static string DisplayName(this CombatStance stance) => stance switch
    {
        CombatStance.Mutual => "Mutual Engagement",
        CombatStance.AttackerOnly => "Attacker vs. Defender",
        CombatStance.AirAttack => "Air Strike",
        CombatStance.AirPatrol => "Air Patrol",
        _ => stance.ToString(),
    };

    public static string Detail(this CombatStance stance) => stance switch
    {
        CombatStance.Mutual =>
            "Both sides attack. Two combat cycles run at once, so the battle resolves twice as fast.",
        CombatStance.AttackerOnly =>
            "The attacker attacks; the defender returns defensive damage only.",
        CombatStance.AirAttack =>
            "Aircraft attack. The defender's damage is applied first, then the aircraft's.",
        CombatStance.AirPatrol =>
            "Aircraft patrol. Half damage is dealt every 15 minutes, and return fire is halved too.",
        _ => string.Empty,
    };

    /// <summary>Minutes of game time between damage exchanges.</summary>
    public static double IntervalMinutes(this CombatStance stance) =>
        stance == CombatStance.AirPatrol ? 15 : 30;

    /// <summary>Patrol halves both sides' damage.</summary>
    public static double DamageMultiplier(this CombatStance stance) =>
        stance == CombatStance.AirPatrol ? 0.5 : 1.0;
}
