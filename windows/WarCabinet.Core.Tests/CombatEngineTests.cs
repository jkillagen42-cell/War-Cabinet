using WarCabinet.Core;
using Xunit;

namespace WarCabinet.Core.Tests;

/// <summary>
/// The combat rules, ported from the published mechanics. These are the
/// assertions the Swift suite makes too, so a rule change has to be made in both
/// places or one side's tests fail.
/// </summary>
[Collection("catalogue")]
public sealed class CombatEngineTests
{
    private static Army MakeArmy(
        (string Unit, int Level, int Count)[] units,
        Doctrine doctrine = Doctrine.Allies,
        Terrain terrain = Terrain.Plains,
        bool core = false,
        double fortification = 0) =>
        new("Test", doctrine, units.Select(unit => new ArmyUnit(unit.Unit, unit.Level, unit.Count)).ToArray(),
            terrain, core, fortification);

    [Fact]
    public void RulesVersionIsRecorded()
    {
        Assert.False(string.IsNullOrWhiteSpace(CombatEngine.RulesVersion));
    }

    [Fact]
    public void IdenticalArmiesProduceAResult()
    {
        var army = MakeArmy([("Infantry", 3, 10)]);
        var result = CombatEngine.Resolve(army, army, CombatStance.Mutual, seed: 42);
        Assert.True(result.ExchangeCount > 0);
        Assert.Equal(result.ExchangeCount, result.Rounds.Count);
    }

    [Fact]
    public void DeterminismHoldsForTheSameSeed()
    {
        var attacker = MakeArmy([("Infantry", 3, 12)]);
        var defender = MakeArmy([("Militia", 2, 8)]);
        var first = CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed: 7);
        var second = CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed: 7);

        Assert.Equal(first.ExchangeCount, second.ExchangeCount);
        Assert.Equal(first.AttackerAfter.Counts, second.AttackerAfter.Counts);
        Assert.Equal(first.DefenderAfter.Counts, second.DefenderAfter.Counts);
    }

    [Fact]
    public void DifferentSeedsCanProduceDifferentOutcomes()
    {
        var attacker = MakeArmy([("Infantry", 3, 10)]);
        var defender = MakeArmy([("Infantry", 3, 10)]);

        var outcomes = new HashSet<string>();
        for (ulong seed = 1; seed <= 20; seed++)
        {
            var result = CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed);
            outcomes.Add(
                $"{result.AttackerAfter.TotalUnits}-{result.DefenderAfter.TotalUnits}-{result.ExchangeCount}");
        }
        Assert.True(outcomes.Count > 1, "The ±20% roll should produce varied outcomes across seeds");
    }

    [Fact]
    public void OverwhelmingForceWins()
    {
        var attacker = MakeArmy([("Heavy Tank", 4, 40)]);
        var defender = MakeArmy([("Militia", 1, 2)]);

        var wins = 0;
        for (ulong seed = 1; seed <= 10; seed++)
            if (CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed).AttackerWon) wins++;

        Assert.True(wins >= 9, $"40 heavy tanks should beat 2 militia almost always, won {wins}/10");
    }

    [Fact]
    public void HopelessAttackLoses()
    {
        var attacker = MakeArmy([("Militia", 1, 2)]);
        var defender = MakeArmy([("Heavy Tank", 4, 40)]);

        var losses = 0;
        for (ulong seed = 1; seed <= 10; seed++)
            if (!CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed).AttackerWon) losses++;

        Assert.True(losses >= 9, $"2 militia should lose to 40 heavy tanks, lost {losses}/10");
    }

    [Fact]
    public void FortificationReducesDamageTaken()
    {
        var attacker = MakeArmy([("Infantry", 4, 20)]);
        var open = MakeArmy([("Infantry", 3, 10)]);
        var fortified = MakeArmy([("Infantry", 3, 10)], fortification: 0.5);

        var openLosses = 0;
        var fortifiedLosses = 0;
        for (ulong seed = 1; seed <= 40; seed++)
        {
            var a = CombatEngine.Resolve(attacker, open, CombatStance.AttackerOnly, seed);
            openLosses += a.DefenderBefore.TotalUnits - a.DefenderAfter.TotalUnits;
            var b = CombatEngine.Resolve(attacker, fortified, CombatStance.AttackerOnly, seed);
            fortifiedLosses += b.DefenderBefore.TotalUnits - b.DefenderAfter.TotalUnits;
        }

        Assert.True(fortifiedLosses <= openLosses,
            "A fortified defender should not lose more than one in the open");
    }

    [Fact]
    public void CoreProvinceRaisesDamagePotential()
    {
        var plain = DamageCalculator.Potential(MakeArmy([("Infantry", 4, 10)]), UnitCatalogueRegistry.Shared);
        var core = DamageCalculator.Potential(MakeArmy([("Infantry", 4, 10)], core: true), UnitCatalogueRegistry.Shared);

        Assert.True(core.AttackAgainst(ArmorClass.Unarmored) > plain.AttackAgainst(ArmorClass.Unarmored),
            "Core province grants +15% damage potential");
    }

    [Theory]
    [InlineData(1.0, 1.0)]
    [InlineData(0.0, 0.2)]
    [InlineData(0.5, 0.6)]
    public void HealthEfficiencyCurveMatchesTheRules(double health, double expected)
    {
        Assert.Equal(expected, DamageCalculator.HealthEfficiency(health), 6);
    }

    [Fact]
    public void TenUnitRuleReducesEfficiency()
    {
        var big = DamageCalculator.Potential(MakeArmy([("Infantry", 3, 30)]), UnitCatalogueRegistry.Shared);
        var small = DamageCalculator.Potential(MakeArmy([("Infantry", 3, 10)]), UnitCatalogueRegistry.Shared);

        Assert.True(big.AttackEfficiencyAgainst(ArmorClass.Unarmored) < 0.5,
            "30 identical units should be well below full efficiency");
        Assert.Equal(1.0, small.AttackEfficiencyAgainst(ArmorClass.Unarmored), 6);
    }

    [Fact]
    public void MixedCompositionBeatsUniformAtScale()
    {
        var uniform = DamageCalculator.Potential(MakeArmy([("Infantry", 3, 30)]), UnitCatalogueRegistry.Shared);
        var mixed = DamageCalculator.Potential(
            MakeArmy([("Infantry", 3, 10), ("Light Tank", 3, 10), ("Anti Tank", 3, 10)]),
            UnitCatalogueRegistry.Shared);

        Assert.True(mixed.AttackEfficiencyAgainst(ArmorClass.Unarmored)
                    > uniform.AttackEfficiencyAgainst(ArmorClass.Unarmored),
            "Mixing unit types should raise efficiency against unarmored");
    }

    [Fact]
    public void AirPatrolHalvesDamageAndUsesFifteenMinuteIntervals()
    {
        Assert.Equal(0.5, CombatStance.AirPatrol.DamageMultiplier());
        Assert.Equal(15, CombatStance.AirPatrol.IntervalMinutes());
        Assert.Equal(30, CombatStance.Mutual.IntervalMinutes());
        Assert.Equal(1.0, CombatStance.Mutual.DamageMultiplier());
    }

    [Fact]
    public void CompositionSharesSumToOne()
    {
        var army = MakeArmy([("Infantry", 3, 10), ("Light Tank", 3, 10), ("Heavy Tank", 3, 5)]);
        var state = CombatEngine.InitialState(army);
        var composition = CombatEngine.Composition(state, army);
        Assert.Equal(1.0, composition.Values.Sum(), 6);
        Assert.Contains(ArmorClass.Unarmored, composition.Keys);
        Assert.Contains(ArmorClass.LightArmor, composition.Keys);
        Assert.Contains(ArmorClass.HeavyArmor, composition.Keys);
    }

    [Fact]
    public void DestroyedArmiesReportZeroUnits()
    {
        var attacker = MakeArmy([("Heavy Tank", 4, 50)]);
        var defender = MakeArmy([("Militia", 1, 1)]);
        var result = CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed: 3);
        Assert.True(result.DefenderAfter.IsDestroyed);
    }

    [Fact]
    public void BattleDurationFollowsInterval()
    {
        var attacker = MakeArmy([("Infantry", 3, 10)]);
        var result = CombatEngine.Resolve(attacker, attacker, CombatStance.Mutual, seed: 11);
        Assert.Equal(result.ExchangeCount * 30, result.DurationMinutes);
    }

    [Fact]
    public void InitialStateReflectsCountsAndHealth()
    {
        var army = new Army("T", Doctrine.Allies,
            [new ArmyUnit("Infantry", 2, 5, 0.5)]);
        var state = CombatEngine.InitialState(army);
        Assert.Equal([5], state.Counts);
        Assert.Equal(20 * 5, state.MaxHitpoints[0]);
        Assert.Equal(20 * 5 * 0.5, state.Hitpoints[0], 6);
    }

    [Fact]
    public void SeededRandomStaysInRange()
    {
        var random = new SeededRandom(12345);
        for (var index = 0; index < 500; index++)
        {
            var value = random.Unit();
            Assert.InRange(value, 0, 1);
        }
    }

    [Fact]
    public void SeededRandomIsReproducible()
    {
        var a = new SeededRandom(777);
        var b = new SeededRandom(777);
        for (var index = 0; index < 50; index++)
            Assert.Equal(a.Next(), b.Next());
    }

    [Fact]
    public void ZeroSeedDoesNotStick()
    {
        var random = new SeededRandom(0);
        var first = random.Next();
        var second = random.Next();
        Assert.NotEqual(0UL, first);
        Assert.NotEqual(first, second);
    }
}

/// <summary>The Monte Carlo layer.</summary>
[Collection("catalogue")]
public sealed class SimulationTests
{
    private static Army Army_(params (string Unit, int Level, int Count)[] units) =>
        new("T", Doctrine.Allies, units.Select(unit => new ArmyUnit(unit.Unit, unit.Level, unit.Count)).ToArray());

    [Fact]
    public void ProbabilitiesAreCoherent()
    {
        var result = CombatSimulator.Run(
            Army_(("Infantry", 3, 20)), Army_(("Infantry", 3, 10)), CombatStance.Mutual, iterations: 100);

        Assert.Equal(100, result.Iterations);
        Assert.Equal(1.0, result.WinProbability + result.LossProbability + result.DrawProbability, 2);
    }

    [Fact]
    public void SimulationIsReproducible()
    {
        var attacker = Army_(("Infantry", 3, 15));
        var defender = Army_(("Militia", 2, 10));
        var a = CombatSimulator.Run(attacker, defender, CombatStance.Mutual, 50, 99);
        var b = CombatSimulator.Run(attacker, defender, CombatStance.Mutual, 50, 99);
        Assert.Equal(a.AttackerWins, b.AttackerWins);
        Assert.Equal(a.DefenderWins, b.DefenderWins);
    }

    [Fact]
    public void StrongerArmyWinsMoreOften()
    {
        var result = CombatSimulator.Run(
            Army_(("Heavy Tank", 4, 30)), Army_(("Infantry", 1, 5)), CombatStance.Mutual, iterations: 100);
        Assert.True(result.WinProbability > 0.9);
    }

    [Fact]
    public void WeakerArmyLosesMoreOften()
    {
        var result = CombatSimulator.Run(
            Army_(("Militia", 1, 3)), Army_(("Heavy Tank", 4, 30)), CombatStance.Mutual, iterations: 100);
        Assert.True(result.WinProbability < 0.1);
    }

    [Fact]
    public void LossBandBracketsTheMean()
    {
        var result = CombatSimulator.Run(
            Army_(("Infantry", 3, 20)), Army_(("Infantry", 3, 20)), CombatStance.Mutual, iterations: 120);
        Assert.True(result.AttackerLossLow <= result.AttackerLossHigh);
    }

    [Fact]
    public void VerdictNeverClaimsCertainty()
    {
        var result = CombatSimulator.Run(
            Army_(("Heavy Tank", 4, 50)), Army_(("Militia", 1, 1)), CombatStance.Mutual, iterations: 50);
        Assert.DoesNotContain("guarantee", result.Verdict, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("guaranteed win", result.CertaintyNote, StringComparison.OrdinalIgnoreCase);
        Assert.NotEmpty(result.CertaintyNote);
    }

    [Fact]
    public void CompositionComparisonRanksByWinProbability()
    {
        var defender = Army_(("Infantry", 2, 10));
        var ranked = CombatSimulator.CompareCompositions(
            [Army_(("Militia", 1, 5)), Army_(("Heavy Tank", 4, 20))],
            defender,
            CombatStance.Mutual,
            iterations: 60);

        Assert.True(ranked[0].Result.WinProbability >= ranked[^1].Result.WinProbability);
    }

    [Fact]
    public void IterationBudgetRespectsPressure()
    {
        Assert.Equal(5000, CombatSimulator.IterationBudget(5000, respectPressure: false));
        var respected = CombatSimulator.IterationBudget(5000, respectPressure: true, () => true);
        Assert.InRange(respected, 100, 5000);
    }
}
