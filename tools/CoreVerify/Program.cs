using WarCabinet.Core;

// A dependency-free regression runner for the core engine.
//
// This exists alongside the xUnit suite (windows/WarCabinet.Core.Tests) for two
// reasons: it runs anywhere the SDK is present with no package restore, which
// makes it usable in constrained sandboxes; and it exercises several layers in a
// single pass, including the full parity comparison against the Swift corpus.
//
// The xUnit suite remains the primary suite for CI on Windows. This runner and
// that suite assert the same rules; a failure in either is a real failure.

var checks = 0;
var failures = new List<string>();

void Check(bool condition, string message)
{
    checks++;
    if (!condition) failures.Add(message);
}

void Section(string name) => Console.WriteLine($"• {name}");

var root = FindRoot();
var catalogue = UnitCatalogue.FromFile(Path.Combine(root, "shared", "unit-catalogue.txt"));
UnitCatalogueRegistry.Initialise(catalogue);

// MARK: Catalogue

Section("Catalogue");
Check(catalogue.LoadError is null, "catalogue load error");
Check(catalogue.Records.Count == 174, $"expected 174 records, got {catalogue.Records.Count}");
Check(catalogue.UnitNames.Count == 38, $"expected 38 unit types, got {catalogue.UnitNames.Count}");

foreach (var category in UnitCategoryInfo.All)
    Check(catalogue.RecordsIn(category).Any(), $"no records in {category}");

var resolved = 0;
var resolutionFailures = 0;
foreach (var unit in catalogue.UnitNames)
{
    foreach (var level in catalogue.DescribedLevels(unit))
    {
        foreach (var doctrine in Enum.GetValues<Doctrine>())
        {
            switch (catalogue.Resolve(unit, level, doctrine))
            {
                case CatalogueLookup.Found found when found.Record.Hitpoints > 0:
                    resolved++;
                    break;
                default:
                    resolutionFailures++;
                    break;
            }
        }
    }
}
Check(resolutionFailures == 0, $"{resolutionFailures} resolution failures");
Check(resolved > 600, $"resolved set too small: {resolved}");
Console.WriteLine($"  resolved {resolved} unit/level/doctrine combinations");

var alliesObserved = true;
var derivedEstimated = true;
foreach (var unit in catalogue.UnitNames)
{
    foreach (var level in catalogue.DescribedLevels(unit))
    {
        var allies = catalogue.Resolve(unit, level, Doctrine.Allies).RecordOrNull;
        if (allies is not null && allies.Provenance != Provenance.Observed) alliesObserved = false;

        foreach (var doctrine in new[] { Doctrine.Axis, Doctrine.Comintern, Doctrine.PanAsian })
        {
            var record = catalogue.Resolve(unit, level, doctrine).RecordOrNull;
            if (record is not null && record.Provenance != Provenance.Estimated) derivedEstimated = false;
        }
    }
}
Check(alliesObserved, "Allies records must be observed");
Check(derivedEstimated, "Derived doctrines must be estimated");

Check(catalogue.Resolve("Nonexistent Tank", 1, Doctrine.Allies) is CatalogueLookup.UnknownUnit,
    "unknown unit must not resolve");
Check(catalogue.Resolve("Infantry", 99, Doctrine.Allies) is CatalogueLookup.LevelNotPublished,
    "unpublished level must not resolve");
Check(DoctrineResolver.Scale(100, -30) == 70, "doctrine scaling");
Check(DoctrineResolver.Scale(100, 15) == 115, "doctrine scaling positive");

// MARK: Combat engine

Section("Combat engine");

Army MakeArmy((string Unit, int Level, int Count)[] units, bool core = false, double fortification = 0) =>
    new("Test", Doctrine.Allies,
        units.Select(unit => new ArmyUnit(unit.Unit, unit.Level, unit.Count)).ToArray(),
        Terrain.Plains, core, fortification);

{
    var army = MakeArmy([("Infantry", 3, 10)]);
    var result = CombatEngine.Resolve(army, army, CombatStance.Mutual, seed: 42);
    Check(result.ExchangeCount > 0, "exchanges should be positive");
    Check(result.Rounds.Count == result.ExchangeCount, "rounds should match exchanges");
}

{
    var attacker = MakeArmy([("Infantry", 3, 12)]);
    var defender = MakeArmy([("Militia", 2, 8)]);
    var a = CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed: 7);
    var b = CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed: 7);
    Check(a.ExchangeCount == b.ExchangeCount, "seeded runs should match");
    Check(a.AttackerAfter.Counts.SequenceEqual(b.AttackerAfter.Counts), "seeded attacker counts");
    Check(a.DefenderAfter.Counts.SequenceEqual(b.DefenderAfter.Counts), "seeded defender counts");
}

{
    var outcomes = new HashSet<string>();
    var attacker = MakeArmy([("Infantry", 3, 10)]);
    for (ulong seed = 1; seed <= 20; seed++)
    {
        var result = CombatEngine.Resolve(attacker, attacker, CombatStance.Mutual, seed);
        outcomes.Add($"{result.AttackerAfter.TotalUnits}-{result.DefenderAfter.TotalUnits}-{result.ExchangeCount}");
    }
    Check(outcomes.Count > 1, "the ±20% roll should vary outcomes across seeds");
}

{
    var attacker = MakeArmy([("Heavy Tank", 4, 40)]);
    var defender = MakeArmy([("Militia", 1, 2)]);
    var wins = 0;
    for (ulong seed = 1; seed <= 10; seed++)
        if (CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed).AttackerWon) wins++;
    Check(wins >= 9, $"40 heavy tanks should beat 2 militia (wins: {wins})");
}

{
    var attacker = MakeArmy([("Militia", 1, 2)]);
    var defender = MakeArmy([("Heavy Tank", 4, 40)]);
    var losses = 0;
    for (ulong seed = 1; seed <= 10; seed++)
        if (!CombatEngine.Resolve(attacker, defender, CombatStance.Mutual, seed).AttackerWon) losses++;
    Check(losses >= 9, $"2 militia should lose to 40 heavy tanks (losses: {losses})");
}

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
    Check(fortifiedLosses <= openLosses,
        $"fortification should reduce losses ({fortifiedLosses} vs {openLosses})");
}

{
    var plain = DamageCalculator.Potential(MakeArmy([("Infantry", 4, 10)]), catalogue);
    var core = DamageCalculator.Potential(MakeArmy([("Infantry", 4, 10)], core: true), catalogue);
    Check(core.AttackAgainst(ArmorClass.Unarmored) > plain.AttackAgainst(ArmorClass.Unarmored),
        "core province should raise damage potential");
}

Check(Math.Abs(DamageCalculator.HealthEfficiency(1.0) - 1.0) < 1e-9, "health efficiency at full");
Check(Math.Abs(DamageCalculator.HealthEfficiency(0.0) - 0.2) < 1e-9, "health efficiency at zero");
Check(Math.Abs(DamageCalculator.HealthEfficiency(0.5) - 0.6) < 1e-9, "health efficiency at half");

{
    var big = DamageCalculator.Potential(MakeArmy([("Infantry", 3, 30)]), catalogue);
    var small = DamageCalculator.Potential(MakeArmy([("Infantry", 3, 10)]), catalogue);
    Check(big.AttackEfficiencyAgainst(ArmorClass.Unarmored) < 0.5, "30 units below full efficiency");
    Check(Math.Abs(small.AttackEfficiencyAgainst(ArmorClass.Unarmored) - 1.0) < 1e-9, "10 units at full");
}

{
    var uniform = DamageCalculator.Potential(MakeArmy([("Infantry", 3, 30)]), catalogue);
    var mixed = DamageCalculator.Potential(
        MakeArmy([("Infantry", 3, 10), ("Light Tank", 3, 10), ("Anti Tank", 3, 10)]), catalogue);
    Check(mixed.AttackEfficiencyAgainst(ArmorClass.Unarmored)
          > uniform.AttackEfficiencyAgainst(ArmorClass.Unarmored),
        "mixed composition should raise efficiency");
}

Check(CombatStance.AirPatrol.DamageMultiplier() == 0.5, "air patrol halves damage");
Check(CombatStance.AirPatrol.IntervalMinutes() == 15, "air patrol 15 minute intervals");
Check(CombatStance.Mutual.IntervalMinutes() == 30, "melee 30 minute intervals");

{
    var army = MakeArmy([("Infantry", 3, 10), ("Light Tank", 3, 10), ("Heavy Tank", 3, 5)]);
    var state = CombatEngine.InitialState(army);
    var composition = CombatEngine.Composition(state, army);
    Check(Math.Abs(composition.Values.Sum() - 1.0) < 1e-9, "composition shares sum to 1");
    Check(composition.ContainsKey(ArmorClass.Unarmored), "unarmored share");
    Check(composition.ContainsKey(ArmorClass.LightArmor), "light armour share");
    Check(composition.ContainsKey(ArmorClass.HeavyArmor), "heavy armour share");
}

{
    var random = new SeededRandom(12345);
    var inRange = true;
    for (var index = 0; index < 500; index++)
    {
        var value = random.Unit();
        if (value < 0 || value >= 1) inRange = false;
    }
    Check(inRange, "seeded random stays in range");
}

{
    var a = new SeededRandom(777);
    var b = new SeededRandom(777);
    var same = true;
    for (var index = 0; index < 50; index++)
        if (a.Next() != b.Next()) same = false;
    Check(same, "seeded random is reproducible");
}

// MARK: Simulation

Section("Simulation");

Army SimArmy((string Unit, int Level, int Count)[] units) => MakeArmy(units);

{
    var result = CombatSimulator.Run(
        SimArmy([("Infantry", 3, 20)]), SimArmy([("Infantry", 3, 10)]), CombatStance.Mutual, 100);
    Check(result.Iterations == 100, "iteration count");
    var total = result.WinProbability + result.LossProbability + result.DrawProbability;
    Check(Math.Abs(total - 1.0) < 0.02, $"probabilities sum to 1, got {total}");
}

{
    var a = CombatSimulator.Run(
        SimArmy([("Infantry", 3, 15)]), SimArmy([("Militia", 2, 10)]), CombatStance.Mutual, 50, 99);
    var b = CombatSimulator.Run(
        SimArmy([("Infantry", 3, 15)]), SimArmy([("Militia", 2, 10)]), CombatStance.Mutual, 50, 99);
    Check(a.AttackerWins == b.AttackerWins, "simulation reproducible");
}

{
    var strong = CombatSimulator.Run(
        SimArmy([("Heavy Tank", 4, 30)]), SimArmy([("Infantry", 1, 5)]), CombatStance.Mutual, 100);
    Check(strong.WinProbability > 0.9, $"strong army should win ({strong.WinProbability})");
    var weak = CombatSimulator.Run(
        SimArmy([("Militia", 1, 3)]), SimArmy([("Heavy Tank", 4, 30)]), CombatStance.Mutual, 100);
    Check(weak.WinProbability < 0.1, $"weak army should lose ({weak.WinProbability})");
}

{
    var result = CombatSimulator.Run(
        SimArmy([("Heavy Tank", 4, 50)]), SimArmy([("Militia", 1, 1)]), CombatStance.Mutual, 50);
    Check(!result.Verdict.Contains("guarantee", StringComparison.OrdinalIgnoreCase),
        "verdict must not claim certainty");
    Check(result.CertaintyNote.Length > 0, "certainty note present");
}

// MARK: Cabinet

Section("Cabinet");

Campaign SampleCampaign()
{
    var campaign = Campaign.Create("Test Round");
    campaign.Nation.DayOfGame = 10;
    campaign.Provinces =
    [
        new ProvinceRecord
        {
            Name = "Bavaria", IsCapital = true, IsUrban = true, Morale = 62,
            Produces = ResourceType.Food, IsOwned = true, Provenance = Provenance.Observed,
        },
        new ProvinceRecord
        {
            Name = "Saxony", IsUrban = true, Morale = 30, Produces = ResourceType.Metal,
            IsOwned = true, Provenance = Provenance.Observed,
        },
    ];
    campaign.Armies =
    [
        new ArmyRecord
        {
            Name = "1st Army", IsFriendly = true, Units = [new ArmyUnit("Infantry", 2, 10)],
            ProvinceName = "Saxony", Provenance = Provenance.Observed,
        },
    ];
    return campaign;
}

{
    var briefing = Cabinet.Convene(SampleCampaign());
    Check(briefing.Findings.Count > 0, "cabinet should produce findings");
    Check(briefing.Findings.Any(finding =>
        finding.Title.Contains("Saxony") && finding.Title.Contains("morale")), "critical morale flagged");
    Check(briefing.Findings.Any(finding => finding.Department == Department.Diplomacy), "diplomacy reports");
    Check(briefing.Quality.Observed > 0, "evidence quality counted");
    Check(briefing.NationalStatus is OperationalStatus.Critical or OperationalStatus.Caution,
        "national status reflects worst finding");

    var settings = AppSettings.Default();
    settings.EmergencyStopEngaged = true;
    Check(Cabinet.DraftOrders(briefing, [], settings).Count == 0,
        "no orders while the emergency stop is engaged");

    var drafted = Cabinet.DraftOrders(briefing, [], AppSettings.Default());
    Check(drafted.Count > 0, "drafting should produce orders");
    foreach (var order in drafted)
    {
        Check(order.Objective.Length > 0 && order.Reasoning.Length > 0 && order.Risk.Length > 0,
            $"{order.Title} is missing a field");
        Check(order.GuidedSteps.Count > 0, $"{order.Title} has no guided steps");
        Check(order.ExpiresAt is not null, $"{order.Title} has no expiry");
        Check(order.Status == OrderStatus.Pending, $"{order.Title} is not pending");
    }

    Check(Cabinet.DraftOrders(briefing, drafted, AppSettings.Default()).Count == 0,
        "re-running the cabinet must not duplicate live orders");

    drafted[0].Status = OrderStatus.Rejected;
    Check(Cabinet.DraftOrders(briefing, drafted, AppSettings.Default())
        .Any(order => order.DedupeKey == drafted[0].DedupeKey), "a rejected action may be proposed again");
}

{
    var campaign = Campaign.Create("Empty");
    Check(Cabinet.Convene(campaign).Findings.Count > 0, "even an empty campaign is briefed");
    foreach (var conflict in Cabinet.Convene(campaign).Conflicts)
        Check(conflict.Departments.Count >= 2 && conflict.Resolution.Length > 0, "conflict is complete");
}

Check(StrategyRules.Worst([OperationalStatus.Sound, OperationalStatus.Caution]) == OperationalStatus.Caution,
    "worst status");
Check(StrategyRules.TerrainLabel(0.5) == "+50%", "terrain label");
Check(StrategyRules.HoursRemaining(1200, 100) == 12, "hours remaining");

// MARK: Parity

Section("Parity (C# against the Swift corpus)");

{
    var corpusPath = Path.Combine(root, "shared", "parity-corpus.json");
    if (!File.Exists(corpusPath))
    {
        Check(false, "parity corpus is missing");
    }
    else
    {
        var corpus = System.Text.Json.JsonSerializer.Deserialize<ParityCorpus>(
            File.ReadAllText(corpusPath),
            new System.Text.Json.JsonSerializerOptions
            {
                PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase,
                PropertyNameCaseInsensitive = true,
            });

        if (corpus is null)
        {
            Check(false, "parity corpus could not be read");
        }
        else
        {
            var actual = ParityCases.CatalogueCases(catalogue)
                .ToDictionary(item => item.Id, StringComparer.Ordinal);

            var parityFailures = 0;
            var compared = 0;

            foreach (var expected in corpus.Cases)
            {
                if (!actual.TryGetValue(expected.Id, out var found))
                {
                    parityFailures++;
                    if (parityFailures <= 5) Console.WriteLine($"  missing case: {expected.Id}");
                    continue;
                }

                foreach (var (key, expectedValue) in expected.Values)
                {
                    compared++;
                    if (!found.Values.TryGetValue(key, out var actualValue)
                        || (!(double.IsNaN(expectedValue) && double.IsNaN(actualValue))
                            && Math.Abs(expectedValue - actualValue) > 1e-9))
                    {
                        parityFailures++;
                        if (parityFailures <= 5)
                            Console.WriteLine(
                                $"  {expected.Id}: {key} expected {expectedValue:R} got {actualValue:R}");
                    }
                }
            }

            Check(parityFailures == 0, $"{parityFailures} parity mismatches");
            Check(compared > 30000, $"parity comparison too small: {compared}");
            Console.WriteLine(
                $"  compared {compared} values across {corpus.Cases.Count} cases, {parityFailures} mismatches");
        }
    }
}

// MARK: Summary

Console.WriteLine();
if (failures.Count == 0)
{
    Console.WriteLine($"PASS {checks} checks");
    return 0;
}

Console.WriteLine($"{failures.Count} of {checks} checks failed:");
foreach (var failure in failures.Take(40)) Console.WriteLine("  " + failure);
return 1;

static string FindRoot()
{
    var directory = new DirectoryInfo(AppContext.BaseDirectory);
    while (directory is not null)
    {
        if (File.Exists(Path.Combine(directory.FullName, "shared", "unit-catalogue.txt")))
            return directory.FullName;
        directory = directory.Parent;
    }
    throw new InvalidOperationException("Could not locate the repository root.");
}
