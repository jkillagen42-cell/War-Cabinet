namespace WarCabinet.Core;

/// <summary>
/// The eleven department rule engines, ported from Advisors.swift.
/// </summary>
/// <remarks>
/// Each general is a deterministic function of campaign state: no network, no
/// model download, no subscription. Where a rule cannot be applied because the
/// evidence is missing, the general says so rather than guessing.
///
/// Titles, detail text and dedupe keys are reproduced exactly, because they are
/// what the parity corpus compares and what the player reads on both platforms.
/// </remarks>
public static class Advisors
{
    public static List<Finding> Army(Campaign campaign, DateTimeOffset? now = null)
    {
        var findings = new List<Finding>();
        var friendly = campaign.FriendlyArmies.ToList();
        var enemy = campaign.EnemyArmies.ToList();

        // 1. Defensive gaps: owned provinces with a guardable centre and no army
        //    near it.
        if (campaign.OwnedProvinces.Any())
        {
            var namedArmyProvinces = friendly
                .Where(army => army.ProvinceName is not null)
                .Select(army => army.ProvinceName!.ToLowerInvariant())
                .ToHashSet(StringComparer.Ordinal);

            foreach (var capital in campaign.OwnedProvinces.Where(province => province.IsCapital))
            {
                if (namedArmyProvinces.Contains(capital.Name.ToLowerInvariant())) continue;

                findings.Add(new Finding
                {
                    Department = Department.Army,
                    Title = $"Capital {capital.Name} appears ungarrisoned",
                    Detail =
                        $"No friendly army was recorded in {capital.Name}. A province centre held without a garrison is taken the moment an enemy reaches it.",
                    Severity = OperationalStatus.Caution,
                    Confidence = 0.55,
                    Evidence = [capital.Id],
                    Proposal = new Finding.OrderProposal
                    {
                        Objective = $"Move a garrison into {capital.Name} and confirm the province centre is held.",
                        DedupeKey = $"army.garrison.{capital.Name.ToLowerInvariant()}",
                        AffectedTargets = [capital.Name],
                        EstimatedMinutes = 120,
                        ExpectedBenefit = "Removes an unguarded capture point in your core territory.",
                        Risk =
                            "Ties down a formation that might be needed on the line. Choose the smallest force that will hold.",
                        Steps =
                        [
                            GuidedStep.Create(
                                "Select the nearest friendly army of 3 or more units.",
                                "Map",
                                "The army interface opens at the bottom of the screen."),
                            GuidedStep.Create(
                                $"Tap Move and target the centre of {capital.Name}.",
                                "Army interface",
                                "A movement order with an arrival time appears on the map."),
                            GuidedStep.Create(
                                $"Confirm the army is marked as stationed in {capital.Name} on arrival.",
                                "Map",
                                "The province centre shows a friendly army marker."),
                        ],
                    },
                });
            }
        }

        // 2. Over-large stacks: units past the tenth contribute nothing on
        //    offence.
        foreach (var army in friendly.Where(army => army.TotalUnits > StrategyRules.FullEfficiencyStackSize * 2))
        {
            findings.Add(new Finding
            {
                Department = Department.Army,
                Title = $"{army.Name} is over-stacked at {army.TotalUnits} units",
                Detail =
                    $"Only the ten strongest damage values count in a fight. Beyond roughly {StrategyRules.FullEfficiencyStackSize * 2} units the extra mass mostly adds upkeep and marching time, not fighting power. Split it, or widen the front with it.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.8,
                Evidence = [army.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective =
                        $"Split {army.Name} into two balanced formations, each under {StrategyRules.FullEfficiencyStackSize * 2} units.",
                    DedupeKey = $"army.split.{army.Id}",
                    AffectedTargets = [army.Name],
                    EstimatedMinutes = 30,
                    ExpectedBenefit = "Two usable formations instead of one that fights below its strength.",
                    Risk =
                        "Split armies are easier to defeat in detail. Keep the halves close enough to support one another.",
                    Steps =
                    [
                        GuidedStep.Create($"Select {army.Name}.", "Map", "The army interface lists its units."),
                        GuidedStep.Create(
                            "Use Split Army, then distribute units so each half has anti-armour and anti-infantry coverage.",
                            "Army interface",
                            "Two armies exist where one did."),
                        GuidedStep.Create("Give each half a station or a march order.", "Map",
                            "Neither half is left idle in the open."),
                    ],
                },
            });
        }

        // 3. Doctrine counter: visible enemy armour against own anti-armour.
        if (CounterMismatch(friendly, enemy) is { } mismatch) findings.Add(mismatch);

        // 4. No intelligence at all on the enemy is itself a finding.
        if (enemy.Count == 0 && campaign.Nation.DayOfGame > 2)
        {
            findings.Add(new Finding
            {
                Department = Department.Intelligence,
                Title = "No enemy formations are on file",
                Detail =
                    "Nothing has been recorded about enemy armies. Every land recommendation from this department carries the same caveat until something is: it is advice about your army in isolation.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.9,
                Proposal = new Finding.OrderProposal
                {
                    Objective = "Collect intelligence on the nearest enemy nation before committing to an offensive.",
                    DedupeKey = $"intel.no.enemy.{campaign.Nation.DayOfGame}",
                    EstimatedMinutes = 10,
                    ExpectedBenefit =
                        "Turns blind advice into advice grounded in what is actually opposite you.",
                    Risk = "Espionage costs gold. Reconnaissance with fast units costs only time and fuel.",
                    Steps =
                    [
                        GuidedStep.Create(
                            "Send a fast unit — Armored Car or Motorized Infantry — towards the nearest enemy border.",
                            "Map",
                            "Enemy province centres and army markers become visible."),
                        GuidedStep.Create(
                            "Capture the enemy army panel for each formation you find.",
                            "Map",
                            "The panel shows unit types, counts and health."),
                        GuidedStep.Create(
                            "Import those screenshots with Collect All Intelligence.",
                            "War Cabinet",
                            "Enemy formations appear in the Intelligence tab."),
                    ],
                },
            });
        }

        return findings;
    }

    private static Finding? CounterMismatch(List<ArmyRecord> own, List<ArmyRecord> enemy)
    {
        if (enemy.Count == 0) return null;

        static Dictionary<ArmorClass, int> Mix(List<ArmyRecord> armies)
        {
            var counts = new Dictionary<ArmorClass, int>();
            foreach (var army in armies)
            {
                foreach (var unit in army.Units)
                {
                    var record = UnitCatalogueRegistry.Shared
                        .Resolve(unit.Unit, unit.Level, army.Doctrine).RecordOrNull;
                    if (record is null) continue;
                    counts[record.ArmorClass] = counts.GetValueOrDefault(record.ArmorClass) + unit.Count;
                }
            }
            return counts;
        }

        var theirs = Mix(enemy);
        if (theirs.Count == 0) return null;

        var theirArmour = theirs.GetValueOrDefault(ArmorClass.HeavyArmor) + theirs.GetValueOrDefault(ArmorClass.LightArmor);

        var ourAntiArmour = 0;
        foreach (var army in own)
        {
            foreach (var unit in army.Units)
            {
                var record = UnitCatalogueRegistry.Shared
                    .Resolve(unit.Unit, unit.Level, army.Doctrine).RecordOrNull;
                if (record is null) continue;
                var antiTank = record.Combat.AttackAgainst(ArmorClass.HeavyArmor)
                               + record.Combat.AttackAgainst(ArmorClass.LightArmor);
                var antiInfantry = record.Combat.AttackAgainst(ArmorClass.Unarmored);
                // Count only units meaningfully better against armour than against
                // infantry — that is what makes them a counter.
                if (antiTank > antiInfantry) ourAntiArmour += unit.Count;
            }
        }

        if (theirArmour < 6 || ourAntiArmour * 3 >= theirArmour) return null;

        return new Finding
        {
            Department = Department.Army,
            Title = $"Thin anti-armour against {theirArmour} enemy armoured units",
            Detail =
                "The enemy order of battle on file is heavily armoured. Your formations are strong against infantry but only lightly equipped to break armour. Tanks want Anti-Tank guns, Tank Destroyers, or aircraft carrying anti-armour ordnance.",
            Severity = OperationalStatus.Critical,
            Confidence = 0.65,
            Evidence = enemy.Select(army => army.Id).ToList(),
            Proposal = new Finding.OrderProposal
            {
                Objective =
                    "Raise anti-armour production before the next engagement: Anti-Tank guns or Tank Destroyers in the nearest Tank Plant or Ordnance Foundry.",
                DedupeKey = $"army.antitank.{enemy.Count}",
                AffectedTargets = enemy.Select(army => army.Name).ToList(),
                EstimatedMinutes = 240,
                ExpectedBenefit = "Closes the counter gap the enemy's composition opens.",
                Risk =
                    "Anti-Tank guns are poor attackers. They defend well and should not be marched into the open.",
                Steps =
                [
                    GuidedStep.Create(
                        "Open the build menu in a city with an Ordnance Foundry or Tank Plant.",
                        "City build menu",
                        "Anti-Tank or Tank Destroyer is listed."),
                    GuidedStep.Create("Queue enough to make up the shortfall.", "Build menu",
                        "The units appear in the city's production queue."),
                ],
            },
        };
    }

    public static List<Finding> Industry(Campaign campaign)
    {
        var findings = new List<Finding>();
        if (!campaign.OwnedProvinces.Any()) return findings;

        // Cities whose buildings are known and not yet maxed.
        foreach (var province in campaign.OwnedProvinces.Where(province => province.IsUrban))
        {
            if (province.Buildings.Count == 0) continue;
            var upgradable = province.Buildings.Where(building => !building.IsMaxed && building.Level > 0).ToList();
            if (upgradable.Count == 0) continue;

            // Recommend the industry building first when it is not maxed: province
            // output is tied directly to its Industry level.
            var priority = upgradable.FirstOrDefault(building =>
                               building.Name.Contains("industry", StringComparison.OrdinalIgnoreCase))
                           ?? upgradable[0];

            findings.Add(new Finding
            {
                Department = Department.Industry,
                Title = $"{province.Name}: {priority.DisplayName}",
                Detail =
                    $"{priority.Name} in {province.Name} is at level {priority.Level} of {priority.MaxLevel}. Province output is multiplied by Industry level, so this upgrade pays back every hour of the round, not just once.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.7,
                Evidence = [province.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Upgrade {priority.Name} to level {priority.Level + 1} in {province.Name}.",
                    DedupeKey =
                        $"industry.{province.Name.ToLowerInvariant()}.{priority.Name.ToLowerInvariant()}.{priority.Level}",
                    AffectedTargets = [province.Name, priority.Name],
                    EstimatedMinutes = 240,
                    ExpectedBenefit = "Permanent increase to this province's output for the rest of the round.",
                    Risk =
                        "Construction competes with unit production for resources. Do not start it while a defensive emergency is running.",
                    Steps =
                    [
                        GuidedStep.Create($"Select {province.Name} and open its buildings panel.",
                            "Province panel", "The building list appears with current levels."),
                        GuidedStep.Create($"Tap {priority.Name} and choose upgrade.", "Province panel",
                            "The cost and construction time are shown for confirmation."),
                        GuidedStep.Create("Confirm the upgrade.", "Province panel",
                            $"{priority.Name} shows a construction timer."),
                    ],
                },
            });
        }

        // Morale that is quietly costing production, and below the critical line,
        // the first step towards losing the province.
        foreach (var province in campaign.OwnedProvinces.Where(province => province.Morale < StrategyRules.WatchMorale))
        {
            var isCritical = province.Morale < StrategyRules.CriticalMorale;
            findings.Add(new Finding
            {
                Department = Department.Industry,
                Title = $"{province.Name} morale at {(int)province.Morale}%",
                Detail = isCritical
                    ? $"Province output scales with morale, and at {(int)province.Morale}% this province is in uprising territory. It is producing a fraction of what its buildings are worth and is at risk of rising against you."
                    : $"Province output scales with morale. At {(int)province.Morale}% this province is producing well below what its buildings are worth, and drifting towards uprising territory.",
                Severity = isCritical ? OperationalStatus.Critical : OperationalStatus.Caution,
                Confidence = 0.75,
                Evidence = [province.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Raise morale in {province.Name} back above {(int)StrategyRules.WatchMorale}%.",
                    DedupeKey = $"morale.{province.Name.ToLowerInvariant()}",
                    AffectedTargets = [province.Name],
                    EstimatedMinutes = 1440,
                    ExpectedBenefit = "Restores the province's full production.",
                    Risk =
                        "Gold-fuelled morale boosts are the fee option. Waiting for natural recovery costs only time.",
                    Steps =
                    [
                        GuidedStep.Create($"Open {province.Name} and check for recent conquest or unrest.",
                            "Province panel", "The morale trend and its cause are shown."),
                        GuidedStep.Create(
                            "If the province was recently taken, garrison it and let morale recover; otherwise use a morale boost.",
                            "Province panel", "Morale begins rising at the next day change."),
                    ],
                },
            });
        }

        return findings;
    }

    public static List<Finding> Production(Campaign campaign)
    {
        var findings = new List<Finding>();

        // Idle cities are pure waste: a production building with an empty queue
        // produces nothing for as long as it is empty.
        var citiesWithQueues = campaign.Production
            .Select(item => item.CityName.ToLowerInvariant())
            .ToHashSet(StringComparer.Ordinal);
        var knownCities = campaign.OwnedProvinces.Where(province => province.IsUrban && province.Provenance.IsUsable());

        foreach (var city in knownCities)
        {
            if (citiesWithQueues.Contains(city.Name.ToLowerInvariant())) continue;

            findings.Add(new Finding
            {
                Department = Department.Production,
                Title = $"{city.Name} has an empty production queue",
                Detail =
                    $"No production was recorded in {city.Name}. Every hour an empty queue runs is output the round does not get back.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.6,
                Evidence = [city.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Queue units in {city.Name}'s production buildings.",
                    DedupeKey = $"production.idle.{city.Name.ToLowerInvariant()}",
                    AffectedTargets = [city.Name],
                    EstimatedMinutes = 15,
                    ExpectedBenefit = "Converts idle capacity into formations.",
                    Risk = "Queueing units you do not need spends upkeep. Queue what the army plan calls for.",
                    Steps =
                    [
                        GuidedStep.Create($"Select {city.Name} and open the build menu.", "City build menu",
                            "Available units are listed by production building."),
                        GuidedStep.Create("Queue units until each production building is busy.", "Build menu",
                            "Each building shows a queue and a finish time."),
                    ],
                },
            });
        }

        if (ResourceShortage(campaign) is { } shortage) findings.Add(shortage);

        // The market panel, when it has been read, turns a shortage into a
        // purchase the player can actually make.
        findings.AddRange(MarketBuying(campaign));

        return findings;
    }

    /// <summary>The resources the economy reads as short on the recorded figures.</summary>
    private static List<ResourceType> ShortResources(Campaign campaign)
    {
        var economy = campaign.Economy;
        if (!economy.Provenance.IsUsable() || economy.Stock.Count == 0) return [];

        var shortResources = new List<ResourceType>();
        foreach (var resource in ResourceInfo.Stockpiled)
        {
            var stock = economy.StockOf(resource);
            var income = economy.IncomeOf(resource);
            if (stock is null || income is null) continue;

            if (income <= 0 && stock < 1000)
            {
                shortResources.Add(resource);
                continue;
            }

            var hours = StrategyRules.HoursRemaining(stock, income);
            if (hours is null) continue;
            if (hours < StrategyRules.ShortageHours) shortResources.Add(resource);
        }
        return shortResources;
    }

    /// <summary>
    /// Buying advice from the market panel, for resources the economy reads as
    /// short. Only an offer that was actually read is named, and the cheapest
    /// per unit is chosen. With no market offers the production advice is
    /// exactly what it was before the market was read.
    /// </summary>
    private static List<Finding> MarketBuying(Campaign campaign)
    {
        var findings = new List<Finding>();
        var shortResources = ShortResources(campaign);
        if (shortResources.Count == 0 || campaign.Market.Count == 0) return findings;

        foreach (var resource in shortResources)
        {
            MarketOffer? offer = null;
            foreach (var candidate in campaign.Market)
            {
                if (candidate.Resource != resource || candidate.Direction != MarketDirection.Buy
                    || candidate.Quantity <= 0) continue;
                if (offer is null || candidate.Price / candidate.Quantity < offer.Price / offer.Quantity)
                    offer = candidate;
            }
            if (offer is null) continue;

            var quantity = StrategyRules.CompactFigure(offer.Quantity);
            var price = StrategyRules.CompactFigure(offer.Price);
            findings.Add(new Finding
            {
                Department = Department.Production,
                Title = $"Buy {resource.DisplayName()} on the market",
                Detail =
                    $"{resource.DisplayName()} is short at the recorded income. The market shows an offer to buy {quantity} {resource.DisplayName()} for {price} — the cheapest per unit on file.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.8,
                Evidence = [offer.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Buy {resource.DisplayName()} from the market offer at {price}.",
                    DedupeKey = $"market.buy.{resource.ToWire()}",
                    AffectedTargets = [resource.DisplayName()],
                    EstimatedMinutes = 5,
                    ExpectedBenefit = "Covers the shortfall from an offer that is actually listed.",
                    Risk =
                        "The offer may be taken before you reach it. Check the price per unit against other offers before committing.",
                    Steps =
                    [
                        GuidedStep.Create($"Open the stock market and select the offer for {resource.DisplayName()}.",
                            "Market", "The offer's quantity and price are shown for confirmation."),
                        GuidedStep.Create("Buy the offer and confirm the stock bar rose.", "Market",
                            "The resource bar shows the increased stock."),
                    ],
                },
            });
        }

        return findings;
    }

    private static Finding? ResourceShortage(Campaign campaign)
    {
        var economy = campaign.Economy;
        if (!economy.Provenance.IsUsable() || economy.Stock.Count == 0) return null;

        (ResourceType Resource, double Hours)? worst = null;

        foreach (var resource in ResourceInfo.Stockpiled)
        {
            var stock = economy.StockOf(resource);
            var income = economy.IncomeOf(resource);
            if (stock is null || income is null) continue;

            // A deficit counts as a shortage regardless of stock still on hand.
            if (income <= 0 && stock < 1000)
            {
                worst = (resource, 0);
                continue;
            }

            var hours = StrategyRules.HoursRemaining(stock, income);
            if (hours is null) continue;
            if (hours < StrategyRules.ShortageHours && hours < (worst?.Hours ?? double.PositiveInfinity))
                worst = (resource, hours.Value);
        }

        if (worst is null) return null;
        var (worstResource, worstHours) = worst.Value;

        return new Finding
        {
            Department = Department.Production,
            Title = $"{worstResource.DisplayName()} runs out in {(int)worstHours} hours",
            Detail =
                $"At the recorded income rate, {worstResource.DisplayName()} stock is exhausted in about {(int)worstHours} hours. Production that stalls mid-queue still costs the upkeep it had already begun.",
            Severity = worstHours < 2 ? OperationalStatus.Critical : OperationalStatus.Caution,
            Confidence = 0.85,
            Proposal = new Finding.OrderProposal
            {
                Objective = $"Restore {worstResource.DisplayName()} supply before the stock runs out.",
                DedupeKey = $"production.shortage.{worstResource.ToWire()}",
                EstimatedMinutes = 30,
                ExpectedBenefit = "Keeps production and upkeep running without interruption.",
                Risk =
                    "Buying on the market costs money and a fee; selling another resource may create a second shortage.",
                Steps =
                [
                    GuidedStep.Create($"Open the stock market and check the offers for {worstResource.DisplayName()}.",
                        "Market", "Offers are listed cheapest first."),
                    GuidedStep.Create(
                        "Buy enough to cover 24 hours of consumption, or sell a surplus resource to raise the money.",
                        "Market", "The resource bar shows the increased stock."),
                ],
            },
        };
    }

    public static List<Finding> Logistics(Campaign campaign)
    {
        var findings = new List<Finding>();

        // Armies in enemy territory far from home are the ones that get cut off.
        foreach (var army in campaign.FriendlyArmies.Where(army => army.Terrain == Terrain.EnemyTerritory))
        {
            findings.Add(new Finding
            {
                Department = Department.Logistics,
                Title = $"{army.Name} is operating in enemy territory",
                Detail =
                    "Land units move at half speed in enemy territory and cannot be reinforced as quickly. An army this far forward needs either a clear line home or enough strength to take the province centre it is standing on.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.7,
                Evidence = [army.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Confirm {army.Name} either takes its province centre or has a withdrawal route.",
                    DedupeKey = $"logistics.exposed.{army.Id}",
                    AffectedTargets = [army.Name],
                    EstimatedMinutes = 60,
                    ExpectedBenefit = "Prevents a formation being surrounded while out of supply.",
                    Risk =
                        "Withdrawing forfeits ground already paid for. Reinforcing commits more units to the salient.",
                    Steps =
                    [
                        GuidedStep.Create($"Select {army.Name} and read its arrival and combat status.",
                            "Army interface",
                            "The panel shows whether it is attacking, defending or idle."),
                        GuidedStep.Create("Check the provinces between it and your nearest city.", "Map",
                            "You can name the route a reinforcement would take."),
                    ],
                },
            });
        }

        // Movement orders already past their arrival time are stale records, not
        // live orders, and should be re-observed rather than trusted.
        var stale = campaign.FriendlyArmies
            .Where(army => army.ArrivalAt is { } arrival && arrival < DateTimeOffset.UtcNow.AddHours(-1))
            .ToList();

        if (stale.Count > 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Logistics,
                Title = $"{stale.Count} movement record{(stale.Count == 1 ? "" : "s")} are out of date",
                Detail =
                    "These armies were recorded with an arrival time that has passed. Their position on file is no longer what the game shows.",
                Severity = OperationalStatus.Unknown,
                Confidence = 0.6,
                Evidence = stale.Select(army => army.Id).ToList(),
            });
        }

        // The market panel, when it has been read, turns a surplus into a
        // sale the player can actually make.
        findings.AddRange(MarketSelling(campaign));

        return findings;
    }

    /// <summary>
    /// The resources the economy reads as in surplus: stock above the surplus
    /// hours of income, while income is positive.
    /// </summary>
    private static List<(ResourceType Resource, double Hours)> SurplusResources(Campaign campaign)
    {
        var surplus = new List<(ResourceType Resource, double Hours)>();
        var economy = campaign.Economy;
        if (!economy.Provenance.IsUsable() || economy.Stock.Count == 0) return surplus;

        foreach (var resource in ResourceInfo.Stockpiled)
        {
            var stock = economy.StockOf(resource);
            var income = economy.IncomeOf(resource);
            if (stock is null || income is null || income <= 0) continue;
            var hours = stock.Value / income.Value;
            if (hours >= StrategyRules.SurplusHours) surplus.Add((resource, hours));
        }
        return surplus;
    }

    /// <summary>
    /// Selling advice from the market panel, for resources sitting in surplus.
    /// Only an offer that was actually read is named, and the best price per
    /// unit is chosen. With no market offers the logistics advice is exactly
    /// what it was before the market was read.
    /// </summary>
    private static List<Finding> MarketSelling(Campaign campaign)
    {
        var findings = new List<Finding>();
        var surplus = SurplusResources(campaign);
        if (surplus.Count == 0 || campaign.Market.Count == 0) return findings;

        foreach (var (resource, hours) in surplus)
        {
            MarketOffer? offer = null;
            foreach (var candidate in campaign.Market)
            {
                if (candidate.Resource != resource || candidate.Direction != MarketDirection.Sell
                    || candidate.Quantity <= 0) continue;
                if (offer is null || candidate.Price / candidate.Quantity > offer.Price / offer.Quantity)
                    offer = candidate;
            }
            if (offer is null) continue;

            var quantity = StrategyRules.CompactFigure(offer.Quantity);
            var price = StrategyRules.CompactFigure(offer.Price);
            findings.Add(new Finding
            {
                Department = Department.Logistics,
                Title = $"Sell surplus {resource.DisplayName()} on the market",
                Detail =
                    $"{resource.DisplayName()} stock is at {(int)hours} hours of income, above the {(int)StrategyRules.SurplusHours}-hour surplus line. The market shows an offer to sell {quantity} {resource.DisplayName()} for {price} — the best price per unit on file.",
                Severity = OperationalStatus.Sound,
                Confidence = 0.7,
                Evidence = [offer.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Sell surplus {resource.DisplayName()} into the market offer at {price}.",
                    DedupeKey = $"market.sell.{resource.ToWire()}",
                    AffectedTargets = [resource.DisplayName()],
                    EstimatedMinutes = 5,
                    ExpectedBenefit = "Turns stock above what production needs into money without slowing output.",
                    Risk = "Selling lowers the stock. Keep a reserve above the shortage line in case income falls.",
                    Steps =
                    [
                        GuidedStep.Create($"Open the stock market and select the offer to sell {resource.DisplayName()}.",
                            "Market", "The offer's quantity and price are shown for confirmation."),
                        GuidedStep.Create("Sell the offer and confirm the stock bar still holds a reserve.", "Market",
                            "Money rises and the stock stays above the shortage line."),
                    ],
                },
            });
        }

        return findings;
    }

    public static List<Finding> Intelligence(Campaign campaign, DateTimeOffset? now = null)
    {
        var findings = new List<Finding>();
        var currentTime = now ?? DateTimeOffset.UtcNow;

        var confirmed = campaign.Intel.Where(report => report.IsConfirmed).ToList();
        var inferred = campaign.Intel.Where(report => !report.IsConfirmed).ToList();

        if (campaign.Intel.Count == 0 && campaign.Nation.DayOfGame > 1)
        {
            findings.Add(new Finding
            {
                Department = Department.Intelligence,
                Title = "No intelligence has been recorded",
                Detail =
                    "The cabinet is advising without a single observation about the enemy. Everything below should be read as a plan, not a response.",
                Severity = OperationalStatus.Critical,
                Confidence = 1.0,
            });
        }

        if (inferred.Count > 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Intelligence,
                Title = $"{inferred.Count} item{(inferred.Count == 1 ? "" : "s")} rest on inference, not observation",
                Detail =
                    "These were reasoned out rather than seen. They are kept, marked, and never counted as a sighting when the cabinet weighs an attack.",
                Severity = OperationalStatus.Caution,
                Confidence = 1.0,
                Evidence = inferred.Select(report => report.Id).ToList(),
            });
        }

        if (campaign.LastCollection is { } last
            && currentTime - last.EndedAt > StrategyRules.IntelligenceFreshness)
        {
            var ageHours = (int)((currentTime - last.EndedAt).TotalHours);
            findings.Add(new Finding
            {
                Department = Department.Intelligence,
                Title = $"Intelligence is over {ageHours} hours old",
                Detail =
                    "Armies move. Any recommendation about the enemy's position is now a recommendation about where it used to be.",
                Severity = OperationalStatus.Caution,
                Confidence = 1.0,
                Proposal = new Finding.OrderProposal
                {
                    Objective = "Run a fresh collection before acting on any enemy-facing recommendation.",
                    DedupeKey = $"intel.stale.{ageHours}",
                    EstimatedMinutes = 5,
                    ExpectedBenefit = "Restores the cabinet's picture of the enemy.",
                    Risk = "None. Collection is read-only.",
                    Steps =
                    [
                        GuidedStep.Create("Open the map screen showing your front line.", "Map",
                            "Enemy armies and province centres are visible."),
                        GuidedStep.Create("Capture the screen and import it with Collect All Intelligence.",
                            "War Cabinet", "New observations replace the stale ones."),
                    ],
                },
            });
        }

        if (confirmed.Count > 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Intelligence,
                Title = $"{confirmed.Count} confirmed observation{(confirmed.Count == 1 ? "" : "s")} on file",
                Detail = "Direct sightings and espionage reports, which the cabinet is willing to reason from.",
                Severity = OperationalStatus.Sound,
                Confidence = 1.0,
                Evidence = confirmed.Select(report => report.Id).ToList(),
            });
        }

        return findings;
    }

    public static List<Finding> Research(Campaign campaign)
    {
        var findings = new List<Finding>();
        findings.AddRange(ResearchObservations(campaign));

        if (!campaign.FriendlyArmies.Any()) return findings;

        var catalogue = UnitCatalogueRegistry.Shared;

        // Find the lowest unit level in service. Modernising is almost always
        // worth more than adding more obsolete units.
        (string Unit, int Level, int Count)? lowest = null;
        foreach (var army in campaign.FriendlyArmies)
        {
            foreach (var unit in army.Units)
            {
                var record = catalogue.Resolve(unit.Unit, unit.Level, army.Doctrine).RecordOrNull;
                if (record is null) continue;
                // Boosters cannot be researched, so advising research on them
                // would be advice the player cannot act on.
                if (record.IsBoosterOnly) continue;

                if (lowest is { } current)
                {
                    if (unit.Level < current.Level || (unit.Level == current.Level && unit.Count > current.Count))
                        lowest = (unit.Unit, unit.Level, unit.Count);
                }
                else
                {
                    lowest = (unit.Unit, unit.Level, unit.Count);
                }
            }
        }

        if (lowest is null) return findings;
        var (lowestUnit, lowestLevel, lowestCount) = lowest.Value;

        var best = catalogue.HighestLevel(lowestUnit) ?? lowestLevel;
        if (best <= lowestLevel) return findings;

        var currentRecord = catalogue.Resolve(lowestUnit, lowestLevel, campaign.Nation.Doctrine).RecordOrNull;
        var targetRecord = catalogue.Resolve(lowestUnit, best, campaign.Nation.Doctrine).RecordOrNull;

        string hpGain;
        if (currentRecord is not null && targetRecord is not null && currentRecord.Hitpoints > 0)
        {
            var percent = (targetRecord.Hitpoints / currentRecord.Hitpoints - 1) * 100;
            hpGain = $"{percent.ToString("0", System.Globalization.CultureInfo.InvariantCulture)}% more hitpoints";
        }
        else
        {
            hpGain = "more hitpoints";
        }

        findings.Add(new Finding
        {
            Department = Department.Research,
            Title = $"{lowestUnit} is still at level {lowestLevel}",
            Detail =
                $"{lowestCount} {lowestUnit} at level {lowestLevel} are in service. Researching up to level {best} gives {hpGain} and better damage, and existing units can be upgraded in the field afterwards. This is usually the cheapest strength available.",
            Severity = OperationalStatus.Caution,
            Confidence = 0.7,
            Proposal = new Finding.OrderProposal
            {
                Objective = $"Research {lowestUnit} to a higher level, then upgrade the units already in service.",
                DedupeKey = $"research.{lowestUnit.ToLowerInvariant()}.{lowestLevel}",
                AffectedTargets = [lowestUnit],
                EstimatedMinutes = 600,
                ExpectedBenefit = "Raises the combat value of units you have already paid for.",
                Risk =
                    "Research occupies one of only two slots. An upgrade you need now beats a level you will reach anyway.",
                Steps =
                [
                    GuidedStep.Create(
                        $"Open the research panel and select the {catalogue.CategoryOf(lowestUnit)?.ToWire() ?? "matching"} category.",
                        "Research panel", "The research tree for that category is shown."),
                    GuidedStep.Create($"Select the next available level of {lowestUnit} and start it.",
                        "Research panel", "A research timer appears in one of the two slots."),
                    GuidedStep.Create($"Once complete, select each army containing {lowestUnit} and use Upgrade.",
                        "Army interface", "Units show the new level icon."),
                ],
            },
        });

        return findings;
    }

    /// <summary>
    /// Advice from the research tree itself, when its entries have been read.
    /// </summary>
    /// <remarks>
    /// The department advises from what the panel showed: the next level that
    /// can be started now, with its day of availability and cost. An entry
    /// whose day is still ahead is reported as upcoming, not as available.
    /// Without entries on file this stays silent and falls back to the order of
    /// battle. Mirrors observationFindings in Advisors.swift.
    /// </remarks>
    private static List<Finding> ResearchObservations(Campaign campaign)
    {
        var day = campaign.Nation.DayOfGame;
        var entries = campaign.Research
            .OrderBy(entry => entry.DayOfAvailability)
            .ThenBy(entry => entry.Unit, StringComparer.Ordinal)
            .ThenBy(entry => entry.Level)
            .ToList();
        if (entries.Count == 0) return [];

        static string CostText(Dictionary<ResourceType, double> cost) =>
            string.Join(", ", cost
                .OrderBy(pair => pair.Key.DisplayName(), StringComparer.Ordinal)
                .Select(pair => $"{pair.Key.DisplayName()} {(int)pair.Value}"));

        var findings = new List<Finding>();

        var next = entries.FirstOrDefault(entry => entry.DayOfAvailability <= day);
        if (next is not null)
        {
            findings.Add(new Finding
            {
                Department = Department.Research,
                Title = $"{next.Unit} level {next.Level} is available to research",
                Detail =
                    $"The research tree shows {next.Unit} at level {next.Level}, available from day {next.DayOfAvailability}. Its cost is {CostText(next.Cost)}. Starting it fills one of your two research slots.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.8,
                Evidence = [next.Id],
                Proposal = new Finding.OrderProposal
                {
                    Objective = $"Start research on {next.Unit} level {next.Level}.",
                    DedupeKey = $"research.observed.{next.Unit.ToLowerInvariant()}.{next.Level}",
                    AffectedTargets = [next.Unit],
                    EstimatedMinutes = 5,
                    ExpectedBenefit = $"Puts a research slot to work on the next level of {next.Unit}.",
                    Risk =
                        $"Research occupies one of only two slots. {CostText(next.Cost)} is spent from stock before the level can be used.",
                    Steps =
                    [
                        GuidedStep.Create(
                            $"Open the research panel and select the {UnitCatalogueRegistry.Shared.CategoryOf(next.Unit)?.ToWire() ?? "matching"} category.",
                            "Research panel", "The research tree for that category is shown."),
                        GuidedStep.Create($"Select level {next.Level} of {next.Unit} and start it.",
                            "Research panel", "A research timer appears in one of the two slots."),
                    ],
                },
            });
        }

        var upcoming = entries.Where(entry => entry.DayOfAvailability > day).ToList();
        if (upcoming.Count > 0)
        {
            var list = string.Join(", ", upcoming.Take(3).Select(entry =>
                $"{entry.Unit} level {entry.Level} on day {entry.DayOfAvailability}"));
            findings.Add(new Finding
            {
                Department = Department.Research,
                Title =
                    $"{upcoming.Count} research entr{(upcoming.Count == 1 ? "y is" : "ies are")} not yet available",
                Detail =
                    $"The research tree shows {list}. Nothing can be started for these until their day of availability, so no slot is being wasted on them yet.",
                Severity = OperationalStatus.Sound,
                Confidence = 0.8,
                Evidence = upcoming.Take(3).Select(entry => entry.Id).ToList(),
            });
        }

        return findings;
    }

    public static List<Finding> Air(Campaign campaign)
    {
        var findings = new List<Finding>();
        var catalogue = UnitCatalogueRegistry.Shared;

        var enemyAir = 0;
        foreach (var army in campaign.EnemyArmies)
        {
            foreach (var unit in army.Units)
            {
                var record = catalogue.Resolve(unit.Unit, unit.Level, army.Doctrine).RecordOrNull;
                if (record is null) continue;
                if (record.ArmorClass == ArmorClass.Airplane) enemyAir += unit.Count;
            }
        }

        var ownInterceptor = campaign.FriendlyArmies.Sum(army =>
            army.Units.Where(unit => unit.Unit is "Interceptor" or "Rocket Fighter").Sum(unit => unit.Count));

        var ownAntiAir = campaign.FriendlyArmies.Sum(army =>
            army.Units.Where(unit => unit.Unit is "Anti Air" or "SP Anti Air").Sum(unit => unit.Count));

        if (enemyAir > 0 && ownInterceptor + ownAntiAir == 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Air,
                Title = $"{enemyAir} enemy aircraft with no answer on file",
                Detail =
                    "Enemy air is on record, and nothing in your order of battle is built to meet it. Interceptors deal with aircraft; Anti-Air covers an army in place. Without either, enemy bombers attack with impunity.",
                Severity = OperationalStatus.Critical,
                Confidence = 0.7,
                Evidence = campaign.EnemyArmies.Select(army => army.Id).ToList(),
                Proposal = new Finding.OrderProposal
                {
                    Objective = "Establish air defence: Interceptors for reach, Anti-Air for the cities they will bomb.",
                    DedupeKey = $"air.defence.{enemyAir}",
                    EstimatedMinutes = 300,
                    ExpectedBenefit = "Turn enemy air strikes from free damage into a cost.",
                    Risk =
                        "Interceptors need an Aircraft Factory and an airbase in range. Anti-Air is slower to move but needs no runway.",
                    Steps =
                    [
                        GuidedStep.Create("Check which cities have an Aircraft Factory.", "Map",
                            "Eligible cities are identified."),
                        GuidedStep.Create("Queue Interceptors there, and Anti-Air in the cities nearest the enemy air.",
                            "Build menu", "Both appear in production queues."),
                        GuidedStep.Create("Set an aircraft to Patrol over the threatened city once it is built.",
                            "Army interface", "A patrol circle appears on the map."),
                    ],
                },
            });
        }

        if (ownInterceptor == 0 && ownAntiAir > 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Air,
                Title = "Anti-Air only, no interceptors",
                Detail =
                    "Anti-Air defends where it stands. Without interceptors there is nothing that can reach an enemy bomber before it strikes or chase one that has struck.",
                Severity = OperationalStatus.Caution,
                Confidence = 0.6,
            });
        }

        return findings;
    }

    public static List<Finding> Naval(Campaign campaign)
    {
        var findings = new List<Finding>();

        var transports = campaign.FriendlyArmies
            .Where(army => army.Units.Any(unit => unit.Unit == "Transport Ship"))
            .ToList();
        var escorts = campaign.FriendlyArmies
            .Where(army => army.Units.Any(unit =>
                unit.Unit is "Destroyer" or "Cruiser" or "Battleship" or "Submarine"))
            .ToList();

        if (transports.Count > 0 && escorts.Count == 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Naval,
                Title = "Landings are unescorted",
                Detail =
                    "Transport ships in use with no warship on file. Transports have almost no damage of their own; a single submarine can end a landing.",
                Severity = OperationalStatus.Critical,
                Confidence = 0.65,
                Evidence = transports.Select(army => army.Id).ToList(),
                Proposal = new Finding.OrderProposal
                {
                    Objective =
                        "Escort every transport group with at least one Destroyer, and keep it with them for the whole crossing.",
                    DedupeKey = $"naval.escort.{transports.Count}",
                    AffectedTargets = transports.Select(army => army.Name).ToList(),
                    EstimatedMinutes = 240,
                    ExpectedBenefit = "Turns a defenceless convoy into one that can survive contact.",
                    Risk =
                        "Destroyers are the anti-submarine answer; a landing facing surface ships needs a Cruiser or Battleship instead.",
                    Steps =
                    [
                        GuidedStep.Create("Check which city has a Naval Base that can build Destroyers.",
                            "Build menu", "A production source is identified."),
                        GuidedStep.Create(
                            "Queue a Destroyer and set its destination to the transport group's landing province.",
                            "Map", "The warship's course joins the convoy's."),
                    ],
                },
            });
        }

        return findings;
    }

    public static List<Finding> Diplomacy(Campaign campaign)
    {
        // Diplomacy advice without knowledge of the diplomatic map would be
        // invented, so this stays quiet until something is recorded.
        var diplomaticIntel = campaign.Intel
            .Where(report => report.Source is IntelSource.EspionageReport or IntelSource.SharedIntelligence)
            .ToList();

        if (diplomaticIntel.Count == 0 && campaign.Diplomacy.Count == 0)
        {
            return
            [
                new Finding
                {
                    Department = Department.Diplomacy,
                    Title = "No diplomatic picture on file",
                    Detail =
                        "Coalition membership, treaties and neighbours are not recorded. Any alliance advice would be guesswork, so none is offered until the diplomacy screen has been imported.",
                    Severity = OperationalStatus.Unknown,
                    Confidence = 1.0,
                    Proposal = new Finding.OrderProposal
                    {
                        Objective = "Import the diplomacy screen so the cabinet can see who is aligned with whom.",
                        DedupeKey = "diplomacy.import",
                        EstimatedMinutes = 5,
                        ExpectedBenefit =
                            "Unlocks coalition and treaty advice grounded in the game rather than assumption.",
                        Risk = "None. Reading the diplomacy screen changes nothing in the game.",
                        Steps =
                        [
                            GuidedStep.Create("Open the diplomacy list from the More menu.", "Diplomacy",
                                "Every nation is listed with its relation to you."),
                            GuidedStep.Create("Capture the list and import it with Collect All Intelligence.",
                                "War Cabinet", "Relations appear in the Intelligence tab."),
                        ],
                    },
                },
            ];
        }

        var findings = new List<Finding>();
        if (campaign.Diplomacy.Count > 0) findings.AddRange(RelationFindings(campaign.Diplomacy));

        if (diplomaticIntel.Count > 0)
        {
            findings.Add(new Finding
            {
                Department = Department.Diplomacy,
                Title = $"{diplomaticIntel.Count} diplomatic report{(diplomaticIntel.Count == 1 ? "" : "s")} on file",
                Detail =
                    "Treaties and relations from espionage and shared intelligence. Read these before accepting any offensive plan that assumes a quiet border.",
                Severity = OperationalStatus.Sound,
                Confidence = 0.8,
                Evidence = diplomaticIntel.Select(report => report.Id).ToList(),
            });
        }

        return findings;
    }

    /// <summary>Advice from the diplomacy list itself, when its nations have been read.</summary>
    private static List<Finding> RelationFindings(List<DiplomacyEntry> relations)
    {
        var findings = new List<Finding>();

        var wars = relations.Where(entry => entry.Relation == DiplomaticRelation.War)
            .OrderBy(entry => entry.Nation, StringComparer.Ordinal).ToList();
        if (wars.Count > 0)
        {
            var names = string.Join(", ", wars.Select(entry => entry.Nation));
            findings.Add(new Finding
            {
                Department = Department.Diplomacy,
                Title = $"At war with {names}",
                Detail =
                    $"The diplomacy list shows {(wars.Count == 1 ? "a war" : "wars")} with {names}. Check the front with each before assuming a quiet border.",
                Severity = OperationalStatus.Critical,
                Confidence = 0.9,
                Evidence = wars.Select(entry => entry.Id).ToList(),
            });
        }

        var allies = relations.Where(entry =>
                entry.Relation is DiplomaticRelation.Coalition or DiplomaticRelation.Alliance)
            .OrderBy(entry => entry.Nation, StringComparer.Ordinal).ToList();
        if (allies.Count > 0)
        {
            var names = string.Join(", ", allies.Select(entry => entry.Nation));
            findings.Add(new Finding
            {
                Department = Department.Diplomacy,
                Title = $"Aligned with {names}",
                Detail =
                    $"The diplomacy list shows coalition or alliance with {names}. Their wars are yours to weigh before you commit to a front.",
                Severity = OperationalStatus.Sound,
                Confidence = 0.9,
                Evidence = allies.Select(entry => entry.Id).ToList(),
            });
        }

        var others = relations
            .Where(entry => entry.Relation is not (DiplomaticRelation.War
                or DiplomaticRelation.Coalition or DiplomaticRelation.Alliance))
            .OrderBy(entry => entry.Nation, StringComparer.Ordinal).ToList();
        if (others.Count > 0)
        {
            var list = string.Join(", ", others.Select(entry =>
                $"{entry.Nation} ({entry.Relation.ToWire()})"));
            findings.Add(new Finding
            {
                Department = Department.Diplomacy,
                Title = $"{others.Count} further relation{(others.Count == 1 ? "" : "s")} on file",
                Detail = $"The diplomacy list also shows {list}.",
                Severity = OperationalStatus.Sound,
                Confidence = 0.9,
                Evidence = others.Select(entry => entry.Id).ToList(),
            });
        }

        return findings;
    }

    public static List<Finding> StrategicPlanning(Campaign campaign)
    {
        var findings = new List<Finding>();

        // Phase advice follows the game's own rhythm: early rounds are about
        // economy and research, later ones about mass and reach.
        var day = campaign.Nation.DayOfGame;
        string phase;
        string advice;
        switch (day)
        {
            case <= 5:
                phase = "Opening";
                advice =
                    "Rounds are decided by the shape of the economy, not by battles. Industry levels and research started now compound for every day that follows.";
                break;
            case <= 20:
                phase = "Consolidation";
                advice =
                    "Production is running. This is the window to convert surplus into formations before the first serious offensives, and to garrison what is worth holding.";
                break;
            case <= 45:
                phase = "Contest";
                advice =
                    "Coalitions have formed and fronts are active. Momentum matters more than breadth: take and hold, rather than raid widely.";
                break;
            default:
                phase = "Endgame";
                advice =
                    "Victory points decide this. Every province you hold at the end counts the same whether it was won in week one or week nine.";
                break;
        }

        findings.Add(new Finding
        {
            Department = Department.StrategicPlanning,
            Title = $"Day {day}: {phase} phase",
            Detail = advice,
            Severity = OperationalStatus.Sound,
            Confidence = 0.8,
        });

        if (campaign.Objectives.Count == 0)
        {
            findings.Add(new Finding
            {
                Department = Department.StrategicPlanning,
                Title = "No campaign objective declared",
                Detail =
                    "Without a stated objective the departments optimise against each other: Industry builds, Army attacks, Logistics complains. Set one under Supreme Command.",
                Severity = OperationalStatus.Caution,
                Confidence = 1.0,
            });
        }
        else
        {
            findings.Add(new Finding
            {
                Department = Department.StrategicPlanning,
                Title = $"Standing objective: {campaign.Objectives[0]}",
                Detail = campaign.Objectives.Count > 1
                    ? $"Plus {campaign.Objectives.Count - 1} further objective{(campaign.Objectives.Count == 2 ? "" : "s")} in force."
                    : "Every department is reading this before it advises.",
                Severity = OperationalStatus.Sound,
                Confidence = 1.0,
            });
        }

        return findings;
    }
}
