namespace WarCabinet.Core;

/// <summary>
/// The damage potential of one army against every armour class, plus the
/// efficiency that produced it.
/// </summary>
public sealed class DamagePotential
{
    private readonly double[] _attack;
    private readonly double[] _defense;
    private readonly double[] _attackEfficiency;
    private readonly double[] _defenseEfficiency;

    public DamagePotential(
        double[] attack,
        double[] defense,
        double[] attackEfficiency,
        double[] defenseEfficiency)
    {
        _attack = attack;
        _defense = defense;
        _attackEfficiency = attackEfficiency;
        _defenseEfficiency = defenseEfficiency;
    }

    public double AttackAgainst(ArmorClass armor) => _attack[(int)armor];
    public double DefenseAgainst(ArmorClass armor) => _defense[(int)armor];
    public double AttackEfficiencyAgainst(ArmorClass armor) => _attackEfficiency[(int)armor];
    public double DefenseEfficiencyAgainst(ArmorClass armor) => _defenseEfficiency[(int)armor];
}

/// <summary>
/// Computes damage potential exactly as the game documents it.
/// </summary>
/// <remarks>
/// The order of operations matters and is fixed by the wiki:
/// 1. Sum each unit's base damage against the target class, multiplied by count,
///    terrain strength modifier and the core-province bonus.
/// 2. Keep only the ten strongest contributions per class — an army larger than
///    ten units cannot bring all of them to bear.
/// 3. Divide by the total to get damage efficiency.
/// 4. Multiply by the health-based efficiency.
///
/// This is a port of DamageCalculator.swift. The ordering of floating-point
/// operations is kept the same so results match bit-for-bit in practice.
/// </remarks>
public static class DamageCalculator
{
    /// <summary>Health efficiency: 100% at full health, falling linearly to 20% near zero.</summary>
    public static double HealthEfficiency(double fraction)
    {
        var clamped = Math.Clamp(fraction, 0, 1);
        return 0.2 + 0.8 * clamped;
    }

    public static DamagePotential Potential(Army army, UnitCatalogue catalogue)
    {
        var attack = new double[ArmorClassInfo.All.Length];
        var defense = new double[ArmorClassInfo.All.Length];
        var attackEfficiency = new double[ArmorClassInfo.All.Length];
        var defenseEfficiency = new double[ArmorClassInfo.All.Length];

        // Resolve every unit once.
        var resolved = new List<(UnitRecord Record, int Count, double Health)>();
        foreach (var entry in army.Units)
        {
            if (entry.Count <= 0) continue;
            var record = catalogue.Resolve(entry.Unit, entry.Level, army.Doctrine).RecordOrNull;
            if (record is null) continue;
            resolved.Add((record, entry.Count, entry.HealthFraction));
        }

        for (var armorIndex = 0; armorIndex < ArmorClassInfo.All.Length; armorIndex++)
        {
            var armor = ArmorClassInfo.All[armorIndex];

            // Contribution of one unit of each type against this armour class.
            var attackContributions = new List<double>();
            var defenseContributions = new List<double>();

            foreach (var item in resolved)
            {
                var terrain = item.Record.TerrainEffect(army.Terrain);
                var terrainStrength = 1 + (terrain.StrengthModifier ?? 0);
                var coreBonus = army.InCoreProvince ? 1.15 : 1.0;
                var multiplier = terrainStrength * coreBonus;

                var perUnitAttack = item.Record.Combat.AttackAgainst(armor) * multiplier;
                var perUnitDefense = item.Record.Combat.DefenseAgainst(armor) * multiplier;

                // Each unit in the stack contributes separately, so a stack of 40
                // contributes forty entries and the ten-strongest rule bites.
                for (var index = 0; index < item.Count; index++)
                {
                    attackContributions.Add(perUnitAttack);
                    defenseContributions.Add(perUnitDefense);
                }
            }

            if (attackContributions.Count == 0)
            {
                attack[armorIndex] = 0;
                defense[armorIndex] = 0;
                attackEfficiency[armorIndex] = 1;
                defenseEfficiency[armorIndex] = 1;
                continue;
            }

            // The game uses the ten strongest attack and defence values per class.
            attackContributions.Sort((a, b) => b.CompareTo(a));
            defenseContributions.Sort((a, b) => b.CompareTo(a));

            var topAttack = attackContributions.Take(10).Sum();
            var topDefense = defenseContributions.Take(10).Sum();
            var totalAttack = attackContributions.Sum();
            var totalDefense = defenseContributions.Sum();

            var attackEff = totalAttack > 0 ? topAttack / totalAttack : 1;
            var defenseEff = totalDefense > 0 ? topDefense / totalDefense : 1;

            var healthAttack = WeightedHealthEfficiency(resolved, armor, isAttack: true);
            var healthDefense = WeightedHealthEfficiency(resolved, armor, isAttack: false);

            attack[armorIndex] = topAttack * healthAttack;
            defense[armorIndex] = topDefense * healthDefense;
            attackEfficiency[armorIndex] = attackEff * healthAttack;
            defenseEfficiency[armorIndex] = defenseEff * healthDefense;
        }

        return new DamagePotential(attack, defense, attackEfficiency, defenseEfficiency);
    }

    /// <summary>
    /// Health efficiency averaged across the army, weighted by each unit type's
    /// damage contribution against the class in question.
    /// </summary>
    private static double WeightedHealthEfficiency(
        List<(UnitRecord Record, int Count, double Health)> resolved,
        ArmorClass armor,
        bool isAttack)
    {
        var weighted = 0.0;
        var total = 0.0;
        foreach (var item in resolved)
        {
            var perUnit = isAttack
                ? item.Record.Combat.AttackAgainst(armor)
                : item.Record.Combat.DefenseAgainst(armor);
            var weight = perUnit * item.Count;
            if (weight <= 0) continue;
            weighted += weight * HealthEfficiency(item.Health);
            total += weight;
        }
        return total > 0 ? weighted / total : 1.0;
    }
}
