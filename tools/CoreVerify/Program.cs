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

// MARK: Market panel

Section("Market panel");

List<RecognisedText> Tokens(params string[] strings)
{
    var list = new List<RecognisedText>();
    for (var index = 0; index < strings.Length; index++)
        list.Add(new RecognisedText(strings[index], 1.0 - index * 0.05, 0.9));
    return list;
}

{
    var result = PanelExtractor.Extract(Tokens("Food", "10,000", "1,200", "Buy"), PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 1, "market offer recorded");
    var offer = result.Market.FirstOrDefault();
    Check(offer?.Resource == ResourceType.Food, "market offer resource");
    Check(offer?.Quantity == 10_000, "market offer quantity");
    Check(offer?.Price == 1_200, "market offer price");
    Check(offer?.Direction == MarketDirection.Buy, "market offer direction");
    Check(offer?.Provenance == Provenance.Observed, "market offer provenance");
    Check(result.RecordCount == 1, "market record count");
}

{
    var result = PanelExtractor.Extract(
        Tokens("Food", "10,000", "1,200", "Buy", "Metal", "5,000", "900", "Sell"),
        PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 2, "market offers separate at the next resource name");
    Check(result.Market.Any(offer => offer.Resource == ResourceType.Metal
        && offer.Direction == MarketDirection.Sell && offer.Quantity == 5_000 && offer.Price == 900),
        "market metal sell offer");
}

{
    var result = PanelExtractor.Extract(Tokens("Food", "10,000", "Buy"), PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 0, "market offer without a price is not recorded");
    Check(result.UnreadableFields.Any(field => field.Contains("Food") && field.Contains("price")),
        "market offer without a price says why");
}

{
    var result = PanelExtractor.Extract(Tokens("Food", "10,000", "1,200"), PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 0, "market offer without a direction is not recorded");
    Check(result.UnreadableFields.Any(field => field.Contains("Food") && field.Contains("direction")),
        "market offer without a direction says why");
}

{
    var result = PanelExtractor.Extract(
        Tokens("Food", "Quantity 10,000", "Price 1,200", "Sell"), PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 1, "labelled market offer recorded");
    Check(result.Market.FirstOrDefault()?.Quantity == 10_000 && result.Market.FirstOrDefault()?.Price == 1_200,
        "labelled market offer figures");
}

{
    var result = PanelExtractor.Extract(
        Tokens("Sell 10,000 Food for 1,200 Money"), PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 1, "inline market row recorded");
    Check(result.Market.FirstOrDefault() is { Quantity: 10_000, Price: 1_200, Direction: MarketDirection.Sell },
        "inline market row figures");
}

{
    var result = PanelExtractor.Extract(
        Tokens("Market", "Offer", "Sell", "Buy", "Price"), PanelKind.Market, Doctrine.Allies);
    Check(result.Market.Count == 0 && result.IsEmpty, "market with no offers records nothing");
    Check(result.UnreadableFields.Count > 0, "market with no offers says why");
}

{
    var campaign = Campaign.Create("Market");
    campaign.Nation.DayOfGame = 10;
    campaign.Economy = new EconomySnapshot
    {
        Stock = new Dictionary<ResourceType, double>
        {
            [ResourceType.Food] = 400, [ResourceType.Metal] = 9_000, [ResourceType.Goods] = 9_000,
            [ResourceType.Oil] = 9_000, [ResourceType.RareMaterials] = 9_000,
        },
        HourlyIncome = new Dictionary<ResourceType, double>
        {
            [ResourceType.Food] = 100, [ResourceType.Metal] = 100, [ResourceType.Goods] = 100,
            [ResourceType.Oil] = 100, [ResourceType.RareMaterials] = 100,
        },
        Provenance = Provenance.Observed,
        ObservedAt = DateTimeOffset.UtcNow,
    };
    campaign.Market =
    [
        new MarketOffer
        {
            Resource = ResourceType.Food, Quantity = 10_000, Price = 1_200, Direction = MarketDirection.Buy,
        },
        new MarketOffer
        {
            Resource = ResourceType.Metal, Quantity = 5_000, Price = 900, Direction = MarketDirection.Sell,
        },
    ];

    var production = Advisors.Production(campaign);
    Check(production.Any(finding => finding.Title.Contains("Buy Food on the market")
        && finding.Severity == OperationalStatus.Caution && finding.Proposal?.DedupeKey == "market.buy.food"),
        "production advisor advises buying from a real offer");
    Check(production.Any(finding => finding.Title.Contains("Buy Food on the market")
        && finding.Detail.Contains("10.0k") && finding.Detail.Contains("1.2k")),
        "production advisor names the offer's figures");
    var logistics = Advisors.Logistics(campaign);
    Check(logistics.Any(finding => finding.Title.Contains("Sell surplus Metal on the market")
        && finding.Severity == OperationalStatus.Sound && finding.Proposal?.DedupeKey == "market.sell.metal"),
        "logistics advisor advises selling from a real offer");
    Check(Cabinet.Convene(campaign).Quality.Observed >= 2, "cabinet counts market provenance");

    var noMarket = Campaign.Create("Market");
    noMarket.Nation.DayOfGame = 10;
    noMarket.Economy = campaign.Economy;
    Check(!Advisors.Production(noMarket).Any(finding => finding.Title.Contains("market")),
        "no market offers means no production market advice");
    Check(!Advisors.Logistics(noMarket).Any(finding => finding.Title.Contains("market")),
        "no market offers means no logistics market advice");
}

// MARK: Ranking from decisions

Section("Ranking from decisions");

Order DecidedOrder(string key, Department department, OrderStatus status) => new()
{
    Title = $"T-{key}", Department = department, Objective = $"Objective {key}",
    DedupeKey = key, Status = status,
};

Briefing ProposalBriefing(params (string Key, Department Department, double Confidence)[] proposals) => new()
{
    CampaignId = Guid.NewGuid(),
    GeneratedAt = DateTimeOffset.UtcNow,
    Findings = proposals.Select(proposal => new Finding
    {
        Department = proposal.Department,
        Title = $"T-{proposal.Key}",
        Detail = "Reasoning",
        Severity = OperationalStatus.Caution,
        Confidence = proposal.Confidence,
        Proposal = new Finding.OrderProposal { Objective = $"Objective {proposal.Key}", DedupeKey = proposal.Key },
    }).ToList(),
    NationalStatus = OperationalStatus.Caution,
};

{
    var history = new DecisionHistory(new[]
    {
        DecidedOrder("a", Department.Army, OrderStatus.Approved),
        DecidedOrder("a", Department.Army, OrderStatus.Approved),
        DecidedOrder("b", Department.Army, OrderStatus.Rejected),
        DecidedOrder("c", Department.Air, OrderStatus.Failed),
        DecidedOrder("d", Department.Naval, OrderStatus.Pending),
        DecidedOrder("e", Department.Naval, OrderStatus.Completed),
        DecidedOrder("f", Department.Naval, OrderStatus.Expired),
    });
    Check(history.TallyForAction("a").Approved == 2, "history counts approvals by action");
    Check(history.TallyForAction("b").Rejected == 1, "history counts rejections by action");
    Check(history.TallyForAction("d").Total == 0, "pending is not a decision");
    Check(history.TallyForAction("e").Approved == 1, "completed counts as an approval");
    Check(history.TallyForDepartment(Department.Army).Approved == 2
          && history.TallyForDepartment(Department.Army).Rejected == 1, "history counts by department");
}

{
    var drafted = Cabinet.DraftOrders(
        ProposalBriefing(("rejected", Department.Army, 0.6), ("approved", Department.Army, 0.6)),
        new[]
        {
            DecidedOrder("rejected", Department.Army, OrderStatus.Rejected),
            DecidedOrder("rejected", Department.Army, OrderStatus.Rejected),
            DecidedOrder("approved", Department.Army, OrderStatus.Completed),
            DecidedOrder("approved", Department.Army, OrderStatus.Completed),
        },
        AppSettings.Default());
    Check(drafted.Count == 2, "ranking drafts both proposals");
    Check(drafted[0].DedupeKey == "approved", "an approved action ranks above a rejected one");
    Check(drafted[0].Confidence > 0.6 && drafted[1].Confidence < 0.6, "ranking lifts or lowers confidence");
}

{
    var drafted = Cabinet.DraftOrders(
        ProposalBriefing(("a", Department.Army, 0.5), ("b", Department.Air, 0.5)),
        new[]
        {
            DecidedOrder("x", Department.Army, OrderStatus.Approved),
            DecidedOrder("y", Department.Air, OrderStatus.Failed),
        },
        AppSettings.Default());
    var army = drafted.First(order => order.Department == Department.Army);
    var air = drafted.First(order => order.Department == Department.Air);
    Check(army.Confidence > 0.5 && air.Confidence < 0.5, "department record moves confidence");
    Check(army.Confidence > air.Confidence, "accurate department outweighs the other");
}

Order CompletedOrder(string key, Department department, OrderOutcome? outcome)
{
    var order = DecidedOrder(key, department, OrderStatus.Completed);
    order.Outcome = outcome;
    return order;
}

{
    var approvedWithOutcome = DecidedOrder("a", Department.Army, OrderStatus.Approved);
    approvedWithOutcome.Outcome = OrderOutcome.Achieved;
    var history = new DecisionHistory(new[]
    {
        CompletedOrder("c", Department.Army, OrderOutcome.Achieved),
        CompletedOrder("d", Department.Army, OrderOutcome.NotAchieved),
        CompletedOrder("e", Department.Air, OrderOutcome.Unknown),
        CompletedOrder("f", Department.Air, null),
        approvedWithOutcome,
    });
    Check(history.OutcomesFor(Department.Army).Achieved == 1
          && history.OutcomesFor(Department.Army).Missed == 1,
        "history counts recorded outcomes on completed orders only");
    Check(history.OutcomesFor(Department.Air).Total == 0,
        "unknown and unrecorded outcomes count neither way");
    Check(history.OutcomesFor(Department.Naval).Total == 0,
        "a department with no completed outcomes counts neither way");
}

{
    var drafted = Cabinet.DraftOrders(
        ProposalBriefing(("a", Department.Army, 0.5), ("b", Department.Air, 0.5), ("c", Department.Naval, 0.5)),
        new[]
        {
            CompletedOrder("done", Department.Army, OrderOutcome.Achieved),
            CompletedOrder("missed", Department.Air, OrderOutcome.NotAchieved),
            CompletedOrder("plain", Department.Naval, null),
        },
        AppSettings.Default());
    var army = drafted.First(order => order.Department == Department.Army);
    var air = drafted.First(order => order.Department == Department.Air);
    var naval = drafted.First(order => order.Department == Department.Naval);
    Check(army.Confidence > naval.Confidence, "achieved advice outweighs unjudged advice");
    Check(naval.Confidence > air.Confidence, "missed advice weighs below unjudged advice");
}

{
    var order = DecidedOrder("k", Department.Army, OrderStatus.Completed);
    order.Outcome = OrderOutcome.NotAchieved;
    var json = System.Text.Json.JsonSerializer.Serialize(order, CampaignStore.Json);
    var roundTrip = System.Text.Json.JsonSerializer.Deserialize<Order>(json, CampaignStore.Json);
    Check(roundTrip?.Outcome == OrderOutcome.NotAchieved, "an outcome survives the store's JSON");

    var plain = DecidedOrder("p", Department.Army, OrderStatus.Completed);
    var plainJson = System.Text.Json.JsonSerializer.Serialize(plain, CampaignStore.Json);
    var plainRoundTrip = System.Text.Json.JsonSerializer.Deserialize<Order>(plainJson, CampaignStore.Json);
    Check(plainRoundTrip?.Outcome is null, "an order with no recorded outcome decodes without one");
}

{
    var drafted = Cabinet.DraftOrders(
        ProposalBriefing(("k", Department.Army, 0.5)),
        new[] { DecidedOrder("x", Department.Army, OrderStatus.Approved) },
        AppSettings.Default());
    var order = drafted[0];
    Check(order.DedupeKey == "k" && order.Objective == "Objective k" && order.Title == "T-k",
        "ranking leaves the proposal's words alone");
    Check(order.Reasoning == "Reasoning", "ranking leaves the reasoning alone");
    Check(Math.Abs(order.Confidence - 0.6) < 1e-12, "ranking changes only the confidence");
}

{
    var drafted = Cabinet.DraftOrders(
        ProposalBriefing(("b", Department.Army, 0.5), ("a", Department.Army, 0.5)),
        Array.Empty<Order>(),
        AppSettings.Default());
    Check(drafted.Select(order => order.DedupeKey).SequenceEqual(new[] { "b", "a" }),
        "ties keep the cabinet's own order");
}

// MARK: Campaign digest

Section("Campaign digest");

Order DigestOrder(string key, Department department, OrderStatus status) => new()
{
    Title = $"T-{key}", Department = department, Objective = $"Objective {key}",
    DedupeKey = key, Status = status,
};

{
    var digest = CampaignDigest.Build(
        Campaign.Create("Digest Round"),
        new[]
        {
            DigestOrder("a1", Department.Army, OrderStatus.Approved),
            DigestOrder("a2", Department.Army, OrderStatus.Approved),
            DigestOrder("a3", Department.Army, OrderStatus.Rejected),
            DigestOrder("b1", Department.Air, OrderStatus.Approved),
            DigestOrder("b2", Department.Air, OrderStatus.Rejected),
            DigestOrder("c1", Department.Naval, OrderStatus.Failed),
            DigestOrder("p1", Department.Production, OrderStatus.Pending),
            DigestOrder("e1", Department.Research, OrderStatus.Expired),
        });
    Check(digest.Approved == 3 && digest.Rejected == 2 && digest.Failed == 1,
        "digest counts decisions taken");
    Check(digest.Departments.Select(entry => entry.Department).SequenceEqual(new[]
        { Department.Army, Department.Air, Department.Naval }), "digest ranks departments by accuracy");
    Check(digest.Departments[0].Approved == 2 && digest.Departments[0].Total == 3,
        "digest keeps the decisions behind the figure");
    Check(Math.Abs(digest.Departments[0].Accuracy - 2.0 / 3.0) < 1e-9,
        "digest accuracy is approved over decided");
    Check(digest.Departments[0].Status == OperationalStatus.Caution
          && digest.Departments[^1].Status == OperationalStatus.Critical,
        "digest reads accuracy as a status");
    Check(digest.OpenOrders.Select(order => order.DedupeKey).SequenceEqual(new[] { "a1", "a2", "b1", "p1" }),
        "digest lists open orders only");
    Check(digest.Briefing is null && digest.LastBriefing is null && digest.LastCollection is null,
        "digest without a briefing or collection says so");
}

{
    var campaign = Campaign.Create("Digest Round");
    campaign.Provinces =
    [
        new ProvinceRecord { Name = "Hold", Morale = 85, IsOwned = true },
        new ProvinceRecord { Name = "Watch", Morale = 55, IsOwned = true },
        new ProvinceRecord { Name = "Crisis", Morale = 30, IsOwned = true },
        new ProvinceRecord { Name = "Enemy", Morale = 10, IsOwned = false },
    ];
    var collectionAt = DateTimeOffset.UtcNow.AddHours(-1);
    campaign.LastCollection = new CollectionRecord
    {
        StartedAt = collectionAt.AddMinutes(-1), EndedAt = collectionAt,
        FramesRead = 3, FramesUnreadable = 0, RecordsCreated = 2, RecordsUpdated = 0,
    };
    var briefing = new Briefing
    {
        CampaignId = campaign.Id,
        GeneratedAt = DateTimeOffset.UtcNow.AddMinutes(-10),
        Priorities = ["Army: Hold the line"],
        NationalStatus = OperationalStatus.Sound,
        Quality = new Briefing.EvidenceQuality { Observed = 2 },
    };
    var digest = CampaignDigest.Build(campaign, Array.Empty<Order>(), briefing);
    Check(digest.ProvincesNeedingAttention.Select(province => province.Name)
        .SequenceEqual(new[] { "Crisis", "Watch" }),
        "digest names owned provinces below the watch line, worst first");
    Check(digest.Briefing?.GeneratedAt == briefing.GeneratedAt && digest.LastBriefing == briefing.GeneratedAt,
        "digest carries the latest briefing and when it was made");
    Check(digest.LastCollection == collectionAt, "digest carries when the last collection was made");
}

// MARK: Province dossier

Section("Province dossier");

{
    var target = new ProvinceRecord
    {
        Name = "Bavaria", Morale = 62, Produces = ResourceType.Metal, Terrain = Terrain.Plains,
        IsOwned = true, Provenance = Provenance.Observed,
        Buildings =
        [
            new BuildingRecord { Name = "Industry", Level = 2, MaxLevel = 5 },
            new BuildingRecord { Name = "Fortification", Level = 3, MaxLevel = 5 },
        ],
    };

    var dossier = ProvinceDossier.Build(target, Array.Empty<Order>());
    Check(dossier.Province.Name == "Bavaria" && dossier.Province.Morale == 62, "dossier carries the observed facts");
    Check(dossier.Province.Terrain == Terrain.Plains && dossier.Province.Produces == ResourceType.Metal,
        "dossier carries terrain and production");
    Check(dossier.Buildings.Select(building => building.Name).SequenceEqual(new[] { "Industry", "Fortification" })
          && dossier.Buildings.Select(building => building.Level).SequenceEqual(new[] { 2, 3 }),
        "dossier lists the buildings known with their levels");
    Check(dossier.BriefingAt is null && dossier.Findings.Count == 0 && dossier.OpenOrders.Count == 0,
        "dossier without a briefing or findings is honest");

    Order NamedOrder(string title, string[] targets, OrderStatus status) => new()
    {
        Title = title, Department = Department.Army, Objective = $"Objective {title}",
        DedupeKey = title, AffectedTargets = targets.ToList(), Status = status,
    };
    var named = ProvinceDossier.Build(
        target,
        new[]
        {
            NamedOrder("Garrison Bavaria", ["Bavaria"], OrderStatus.Pending),
            NamedOrder("Industry upgrade", ["Bavaria"], OrderStatus.Approved),
            NamedOrder("Research Infantry", [], OrderStatus.Pending),
            NamedOrder("Garrison Bavaria again", ["Bavaria"], OrderStatus.Completed),
            NamedOrder("Hold Saxony", ["Saxony"], OrderStatus.Pending),
            NamedOrder("Reinforce the Bavaria line", [], OrderStatus.InProgress),
        });
    Check(named.OpenOrders.Select(order => order.Title).SequenceEqual(new[]
        { "Garrison Bavaria", "Industry upgrade", "Reinforce the Bavaria line" }),
        "dossier names only open orders that name the province");

    var cited = new Finding
    {
        Department = Department.Industry, Title = "Industry at level 2",
        Detail = "A building in a province.", Severity = OperationalStatus.Caution,
        Confidence = 0.7, Evidence = [target.Id],
    };
    var namedFinding = new Finding
    {
        Department = Department.Army, Title = "Capital Bavaria appears ungarrisoned",
        Detail = "No friendly army was recorded.", Severity = OperationalStatus.Caution, Confidence = 0.55,
    };
    var other = new Finding
    {
        Department = Department.Research, Title = "Infantry is still at level 2",
        Detail = "Research is available.", Severity = OperationalStatus.Caution, Confidence = 0.7,
    };
    var briefing = new Briefing
    {
        CampaignId = Guid.NewGuid(), GeneratedAt = DateTimeOffset.UtcNow,
        Findings = [cited, namedFinding, other], NationalStatus = OperationalStatus.Caution,
    };
    var withBriefing = ProvinceDossier.Build(target, Array.Empty<Order>(), briefing);
    Check(withBriefing.Findings.Count == 2, "dossier names findings by evidence or name");
    Check(withBriefing.Findings.Any(finding => finding.Title.Contains("Industry at level 2"))
          && withBriefing.Findings.Any(finding => finding.Title.Contains("ungarrisoned")),
        "dossier keeps the findings that name the province");
    Check(withBriefing.BriefingAt == briefing.GeneratedAt, "dossier carries when the briefing was made");
}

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
