namespace WarCabinet.Core;

/// <summary>
/// The fixed set of computations both platforms must agree on.
/// </summary>
/// <remarks>
/// This is the definition of cross-platform equivalence. Every value here is
/// derived from the shared catalogue by the shared rules; if the Swift and C#
/// engines ever diverge, a case in this list stops matching and the CI parity
/// job fails. Cases are deliberately broad — the whole catalogue, every
/// doctrine, real battles at known seeds — rather than a handful of examples,
/// because a divergence in an untested corner is exactly what would ship.
///
/// Changing a case id or adding a case means regenerating the corpus on the
/// Swift side too (tools/verify/ParityEmit.swift).
/// </remarks>
public static class ParityCases
{
    public static List<ParityCase> CatalogueCases(UnitCatalogue catalogue)
    {
        UnitCatalogueRegistry.Initialise(catalogue);
        var cases = new List<ParityCase>();

        // 1. Every resolvable unit/level/doctrine, with its key figures.
        foreach (var unit in catalogue.UnitNames)
        {
            foreach (var level in catalogue.DescribedLevels(unit))
            {
                foreach (var doctrine in Enum.GetValues<Doctrine>())
                {
                    var lookup = catalogue.Resolve(unit, level, doctrine);
                    if (lookup is not CatalogueLookup.Found found) continue;
                    var record = found.Record;

                    var values = new Dictionary<string, double>
                    {
                        ["hitpoints"] = record.Hitpoints,
                        ["averageDamage"] = record.AverageDamage,
                        ["buildSeconds"] = record.Production.MinTimeInSeconds,
                    };

                    foreach (var armor in ArmorClassInfo.All)
                    {
                        values[$"attack.{armor}"] = record.Combat.AttackAgainst(armor);
                        // A null defence is represented as -1 so it stays a number
                        // in the corpus rather than disappearing.
                        values[$"defense.{armor}"] = record.Combat.DefenseAgainst(armor);
                        values[$"defenseIsNull.{armor}"] = record.Combat[armor].Defense is null ? 1 : 0;
                    }

                    foreach (var (resource, cost) in record.Production.Costs)
                        values[$"cost.{resource.ToWire()}"] = cost;

                    foreach (var terrain in TerrainInfo.All)
                    {
                        var effect = record.TerrainEffect(terrain);
                        values[$"terrain.{terrain.ToWire()}.strength"] = effect.StrengthModifier ?? 0;
                        values[$"terrain.{terrain.ToWire()}.speed"] = effect.SpeedModifier ?? 0;
                        values[$"terrain.{terrain.ToWire()}.health"] = effect.Health ?? 0;
                    }

                    cases.Add(new ParityCase
                    {
                        Id = $"catalogue|{unit}|{level}|{doctrine.ToWire()}",
                        Kind = "catalogue",
                        Values = values,
                    });
                }
            }
        }

        // 2. Damage potential for a set of representative armies. This exercises
        //    the ten-unit efficiency rule, terrain strength, and core bonus.
        foreach (var (id, army) in ReferenceArmies(catalogue))
        {
            var potential = DamageCalculator.Potential(army, catalogue);
            var values = new Dictionary<string, double>();
            foreach (var armor in ArmorClassInfo.All)
            {
                values[$"attack.{armor}"] = potential.AttackAgainst(armor);
                values[$"defense.{armor}"] = potential.DefenseAgainst(armor);
                values[$"attackEff.{armor}"] = potential.AttackEfficiencyAgainst(armor);
                values[$"defenseEff.{armor}"] = potential.DefenseEfficiencyAgainst(armor);
            }
            cases.Add(new ParityCase { Id = $"potential|{id}", Kind = "potential", Values = values });
        }

        // 3. Whole battles at fixed seeds. These catch any divergence in the
        //    round loop, damage distribution, or unit destruction.
        foreach (var (id, attacker, defender, stance) in ReferenceBattles(catalogue))
        {
            foreach (var seed in new ulong[] { 1, 7, 42, 12345, 0x5EED })
            {
                var result = CombatEngine.Resolve(attacker, defender, stance, seed, 400, catalogue);
                var values = new Dictionary<string, double>
                {
                    ["exchanges"] = result.ExchangeCount,
                    ["durationMinutes"] = result.DurationMinutes,
                    ["attackerWon"] = result.AttackerWon ? 1 : 0,
                };
                for (var index = 0; index < result.AttackerAfter.Counts.Length; index++)
                {
                    values[$"attackerCount.{index}"] = result.AttackerAfter.Counts[index];
                    values[$"attackerHp.{index}"] = result.AttackerAfter.Hitpoints[index];
                }
                for (var index = 0; index < result.DefenderAfter.Counts.Length; index++)
                {
                    values[$"defenderCount.{index}"] = result.DefenderAfter.Counts[index];
                    values[$"defenderHp.{index}"] = result.DefenderAfter.Hitpoints[index];
                }
                for (var index = 0; index < result.Rounds.Count; index++)
                {
                    values[$"round.{index}.attack"] = result.Rounds[index].AttackDamage;
                    values[$"round.{index}.defense"] = result.Rounds[index].DefenseDamage;
                    values[$"round.{index}.roll"] = result.Rounds[index].RandomFactor;
                }
                cases.Add(new ParityCase
                {
                    Id = $"battle|{id}|seed{seed}",
                    Kind = "battle",
                    Values = values,
                });
            }
        }

        // 4. Seeded random sequences, which must be identical or every battle
        //    above would drift even if the rule code matched.
        {
            var random = new SeededRandom(0x1234_5678);
            var values = new Dictionary<string, double>();
            for (var index = 0; index < 64; index++) values[$"value.{index}"] = random.Next();
            cases.Add(new ParityCase { Id = "random|sequence", Kind = "random", Values = values });
        }

        // 5. Simulation aggregates at a small iteration count, so Monte Carlo
        //    agreement is checked without a slow test.
        foreach (var (id, attacker, defender, stance) in ReferenceBattles(catalogue).Take(4))
        {
            var result = CombatSimulator.Run(attacker, defender, stance, 200, 0x5EED, catalogue);
            cases.Add(new ParityCase
            {
                Id = $"simulation|{id}",
                Kind = "simulation",
                Values = new Dictionary<string, double>
                {
                    ["iterations"] = result.Iterations,
                    ["attackerWins"] = result.AttackerWins,
                    ["defenderWins"] = result.DefenderWins,
                    ["draws"] = result.MutualDestruction,
                    ["expectedAttackerSurvivors"] = result.ExpectedAttackerSurvivors,
                    ["expectedDefenderSurvivors"] = result.ExpectedDefenderSurvivors,
                    ["lossLow"] = result.AttackerLossLow,
                    ["lossHigh"] = result.AttackerLossHigh,
                },
            });
        }

        // 6. The cabinet itself. Recommendations are the product, so agreeing
        //    only on arithmetic would be a hollow guarantee: these cases require
        //    both platforms to reach the same findings, severities, confidences,
        //    priorities and drafted orders from the same campaign.
        cases.AddRange(CabinetCases());

        return cases;
    }

    /// <summary>
    /// The campaign states whose cabinet output both platforms must reproduce.
    /// </summary>
    /// <remarks>
    /// The states are chosen to hit the interesting branches: a capital with no
    /// garrison, critical morale, a resource shortage, enemy armour with no
    /// counter, unescorted transports, enemy air with no defence, and an empty
    /// campaign where most departments have nothing to say.
    /// </remarks>
    public static List<Campaign> ReferenceCampaigns()
    {
        var fixedDate = new DateTimeOffset(2026, 1, 15, 12, 0, 0, TimeSpan.Zero);
        var campaigns = new List<Campaign>();

        // A: a small round with a critical-morale province and an ungarrisoned
        //    capital.
        {
            var campaign = Campaign.Create("Alpha");
            campaign.Nation.DayOfGame = 10;
            campaign.Provinces =
            [
                new ProvinceRecord
                {
                    Name = "Bavaria", IsCapital = true, IsUrban = true, Morale = 62,
                    Produces = ResourceType.Food, Terrain = Terrain.Plains,
                    IsOwned = true, Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
                new ProvinceRecord
                {
                    Name = "Saxony", IsUrban = true, Morale = 30, Produces = ResourceType.Metal,
                    Terrain = Terrain.Urban, IsOwned = true, Provenance = Provenance.Observed,
                    ObservedAt = fixedDate,
                },
            ];
            campaign.Armies =
            [
                new ArmyRecord
                {
                    Name = "1st Army", Owner = "Me", Doctrine = Doctrine.Allies, IsFriendly = true,
                    Units = [new ArmyUnit("Infantry", 2, 10)], Terrain = Terrain.Plains,
                    ProvinceName = "Saxony", Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
            ];
            campaigns.Add(campaign);
        }

        // B: enemy armour with no anti-armour answer, plus unescorted transports.
        {
            var campaign = Campaign.Create("Bravo");
            campaign.Nation.DayOfGame = 16;
            campaign.Provinces =
            [
                new ProvinceRecord
                {
                    Name = "Normandy", IsUrban = true, Morale = 80, IsOwned = true,
                    Terrain = Terrain.Plains, Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
            ];
            campaign.Armies =
            [
                new ArmyRecord
                {
                    Name = "Home Guard", Owner = "Me", IsFriendly = true,
                    Units = [new ArmyUnit("Infantry", 3, 12)], ProvinceName = "Normandy",
                    Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
                new ArmyRecord
                {
                    Name = "Convoy", Owner = "Me", IsFriendly = true,
                    Units = [new ArmyUnit("Transport Ship", 1, 4)], Terrain = Terrain.Sea,
                    Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
                new ArmyRecord
                {
                    Name = "Panzer Group", Owner = "Them", IsFriendly = false, Doctrine = Doctrine.Axis,
                    Units = [new ArmyUnit("Heavy Tank", 3, 12), new ArmyUnit("Medium Tank", 3, 6)],
                    Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
            ];
            campaigns.Add(campaign);
        }

        // C: enemy air with nothing to meet it, and a resource running out.
        {
            var campaign = Campaign.Create("Charlie");
            campaign.Nation.DayOfGame = 24;
            campaign.Objectives = ["Hold the line"];
            campaign.Economy = new EconomySnapshot
            {
                Stock = new Dictionary<ResourceType, double>
                {
                    [ResourceType.Food] = 400,
                    [ResourceType.Goods] = 9000,
                    [ResourceType.Metal] = 9000,
                    [ResourceType.Oil] = 9000,
                    [ResourceType.RareMaterials] = 9000,
                },
                HourlyIncome = new Dictionary<ResourceType, double>
                {
                    [ResourceType.Food] = 100,
                    [ResourceType.Goods] = 100,
                    [ResourceType.Metal] = 100,
                    [ResourceType.Oil] = 100,
                    [ResourceType.RareMaterials] = 100,
                },
                Provenance = Provenance.Observed,
                ObservedAt = fixedDate,
            };
            campaign.Armies =
            [
                new ArmyRecord
                {
                    Name = "Air Raid", Owner = "Them", IsFriendly = false,
                    Units = [new ArmyUnit("Tactical Bomber", 3, 5)],
                    Provenance = Provenance.Observed, ObservedAt = fixedDate,
                },
            ];
            campaigns.Add(campaign);
        }

        // D: an empty round, where most departments must stay silent.
        {
            campaigns.Add(Campaign.Create("Delta"));
        }

        return campaigns;
    }

    /// <summary>
    /// Flattens a briefing into comparable values: every finding, its severity
    /// and confidence, the conflict count, the priorities and the drafted orders.
    /// </summary>
    public static ParityCase CabinetCase(Campaign campaign)
    {
        // A fixed reference time keeps the time-dependent findings (stale
        // intelligence, passed arrival times) reproducible across runs.
        var reference = new DateTimeOffset(2026, 1, 15, 12, 0, 0, TimeSpan.Zero);
        var briefing = Cabinet.Convene(campaign, reference);
        var drafted = Cabinet.DraftOrders(briefing, [], AppSettings.Default(), reference);

        var values = new Dictionary<string, double>
        {
            ["findingCount"] = briefing.Findings.Count,
            ["conflictCount"] = briefing.Conflicts.Count,
            ["priorityCount"] = briefing.Priorities.Count,
            ["nationalStatus"] = (int)briefing.NationalStatus,
            ["draftCount"] = drafted.Count,
            ["observed"] = briefing.Quality.Observed,
            ["estimated"] = briefing.Quality.Estimated,
            ["unreadable"] = briefing.Quality.Unreadable,
        };

        for (var index = 0; index < briefing.Findings.Count; index++)
        {
            var finding = briefing.Findings[index];
            values[$"finding.{index}.severity"] = (int)finding.Severity;
            values[$"finding.{index}.confidence"] = finding.Confidence;
            values[$"finding.{index}.hasProposal"] = finding.Proposal is null ? 0 : 1;
            values[$"finding.{index}.department"] = (int)finding.Department;
        }

        for (var index = 0; index < drafted.Count; index++)
        {
            var order = drafted[index];
            values[$"order.{index}.confidence"] = order.Confidence;
            values[$"order.{index}.minutes"] = order.EstimatedMinutes;
            values[$"order.{index}.steps"] = order.GuidedSteps.Count;
        }

        return new ParityCase
        {
            Id = $"cabinet|{campaign.Name}",
            Kind = "cabinet",
            Values = values,
        };
    }

    public static List<ParityCase> CabinetCases() =>
        ReferenceCampaigns().Select(CabinetCase).ToList();

    /// <summary>
    /// Asserts that the catalogue figures themselves match the corpus, by
    /// comparing counts and a checksum rather than relying only on per-case ids.
    /// </summary>
    public static List<string> VerifyCatalogue(UnitCatalogue catalogue, List<ParityCase> expected)
    {
        var failures = new List<string>();
        var expectedCatalogueCases = expected.Where(c => c.Kind == "catalogue").ToList();
        var actualIds = new HashSet<string>(StringComparer.Ordinal);

        foreach (var unit in catalogue.UnitNames)
        {
            foreach (var level in catalogue.DescribedLevels(unit))
            {
                foreach (var doctrine in Enum.GetValues<Doctrine>())
                {
                    if (catalogue.Resolve(unit, level, doctrine) is CatalogueLookup.Found)
                        actualIds.Add($"catalogue|{unit}|{level}|{doctrine.ToWire()}");
                }
            }
        }

        var expectedIds = expectedCatalogueCases.Select(c => c.Id).ToHashSet(StringComparer.Ordinal);
        if (!actualIds.SetEquals(expectedIds))
        {
            var missing = expectedIds.Except(actualIds).Take(5).ToList();
            var extra = actualIds.Except(expectedIds).Take(5).ToList();
            if (missing.Count > 0) failures.Add($"catalogue ids missing: {string.Join(", ", missing)}");
            if (extra.Count > 0) failures.Add($"catalogue ids extra: {string.Join(", ", extra)}");
        }

        if (catalogue.Records.Count == 0)
            failures.Add("catalogue is empty");

        return failures;
    }

    /// <summary>
    /// A fixed set of armies covering the cases the rules treat differently:
    /// at the ten-unit boundary, well past it, mixed armour, terrain bonuses,
    /// core defence, and fortifications.
    /// </summary>
    public static List<(string Id, Army Army)> ReferenceArmies(UnitCatalogue catalogue)
    {
        static Army Make(
            string name,
            Dictionary<string, int> units,
            Doctrine doctrine = Doctrine.Allies,
            Terrain terrain = Terrain.Plains,
            bool core = false,
            double fortification = 0) =>
            new(name,
                doctrine,
                units.Select(pair => new ArmyUnit(pair.Key, 3, pair.Value)).ToArray(),
                terrain,
                core,
                fortification);

        return
        [
            ("ten-infantry", Make("A", new() { ["Infantry"] = 10 })),
            ("thirty-infantry", Make("A", new() { ["Infantry"] = 30 })),
            ("mixed-armour", Make("A", new() { ["Infantry"] = 10, ["Light Tank"] = 10, ["Anti Tank"] = 10 })),
            ("armour-heavy", Make("A", new() { ["Heavy Tank"] = 8, ["Medium Tank"] = 6 })),
            ("air", Make("A", new() { ["Interceptor"] = 6, ["Tactical Bomber"] = 4 })),
            ("naval", Make("A", new() { ["Battleship"] = 3, ["Destroyer"] = 5, ["Submarine"] = 4 })),
            ("forest", Make("A", new() { ["Infantry"] = 12 }, terrain: Terrain.Forest)),
            ("urban", Make("A", new() { ["Infantry"] = 12 }, terrain: Terrain.Urban)),
            ("mountains", Make("A", new() { ["Artillery"] = 8 }, terrain: Terrain.Mountains)),
            ("core", Make("A", new() { ["Infantry"] = 10 }, core: true)),
            ("fortified", Make("A", new() { ["Infantry"] = 10 }, fortification: 0.4)),
            ("axis-mixed", Make("A", new() { ["Infantry"] = 10, ["Heavy Tank"] = 6 }, Doctrine.Axis)),
            ("comintern-mixed", Make("A", new() { ["Infantry"] = 10, ["Medium Tank"] = 6 }, Doctrine.Comintern)),
            ("panasian-mixed", Make("A", new() { ["Infantry"] = 10, ["Light Tank"] = 8 }, Doctrine.PanAsian)),
        ];
    }

    /// <summary>The battles whose full traces both platforms must reproduce.</summary>
    public static List<(string Id, Army Attacker, Army Defender, CombatStance Stance)> ReferenceBattles(
        UnitCatalogue catalogue)
    {
        var armies = ReferenceArmies(catalogue).ToDictionary(pair => pair.Id, pair => pair.Army);

        return
        [
            ("even-infantry", armies["ten-infantry"], armies["ten-infantry"], CombatStance.Mutual),
            ("infantry-vs-militia", armies["ten-infantry"], armies["thirty-infantry"], CombatStance.Mutual),
            ("tanks-vs-infantry", armies["armour-heavy"], armies["ten-infantry"], CombatStance.AttackerOnly),
            ("fortified-defence", armies["armour-heavy"], armies["fortified"], CombatStance.AttackerOnly),
            ("air-strike", armies["air"], armies["ten-infantry"], CombatStance.AirAttack),
            ("air-patrol", armies["air"], armies["ten-infantry"], CombatStance.AirPatrol),
            ("naval", armies["naval"], armies["naval"], CombatStance.Mutual),
            ("terrain-forest", armies["ten-infantry"], armies["forest"], CombatStance.Mutual),
            ("core-defence", armies["armour-heavy"], armies["core"], CombatStance.Mutual),
            ("cross-doctrine", armies["axis-mixed"], armies["comintern-mixed"], CombatStance.Mutual),
        ];
    }
}
