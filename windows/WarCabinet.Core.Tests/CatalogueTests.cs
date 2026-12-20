using System.Globalization;
using WarCabinet.Core;
using Xunit;

namespace WarCabinet.Core.Tests;

/// <summary>
/// Catalogue integrity. The catalogue is the foundation every calculation stands
/// on, so it is checked exhaustively rather than sampled.
/// </summary>
[Collection("catalogue")]
public sealed class CatalogueTests
{
    private readonly UnitCatalogue _catalogue;

    public CatalogueTests(CatalogueFixture fixture)
    {
        _catalogue = fixture.Catalogue;
    }

    [Fact]
    public void CatalogueLoads()
    {
        Assert.Null(_catalogue.LoadError);
        Assert.NotEmpty(_catalogue.Records);
    }

    [Fact]
    public void CatalogueHasExpectedShape()
    {
        // The shared file is agreed with the Swift side, so its size is part of
        // the contract rather than an incidental number.
        Assert.Equal(174, _catalogue.Records.Count);
        Assert.Equal(38, _catalogue.UnitNames.Count);
    }

    [Fact]
    public void EveryCategoryHasRecords()
    {
        foreach (var category in UnitCategoryInfo.All)
            Assert.True(_catalogue.RecordsIn(category).Any(), $"No records in {category}");
    }

    [Fact]
    public void FullUnitRosterIsPresent()
    {
        // The published unit roster, as agreed with the Swift side in
        // shared/unit-catalogue.txt. It is checked both ways: a name the
        // catalogue does not know would never resolve, and a unit the roster
        // does not list is a unit the cabinet does not advise on.
        var expected = new[]
        {
            "Commandos", "Infantry", "Marines", "Mechanized Infantry",
            "Militia", "Motorized Infantry", "Sniper", "Anti Air",
            "Anti Tank", "Artillery", "SP Anti Air", "SP Artillery",
            "Amphibious Tank", "Armored Car", "Flame Tank", "Heavy Tank",
            "Light Tank", "Medium Tank", "Tank Destroyer", "Attack Bomber",
            "Interceptor", "Naval Bomber", "Strategic Bomber", "Tactical Bomber",
            "Aircraft Carrier", "Battleship", "Cruiser", "Destroyer",
            "Submarine", "Transport Ship", "Flying Bomb", "Nuclear Bomber",
            "Nuclear Rocket", "Railroad Gun", "Rocket", "Rocket Artillery",
            "Rocket Fighter", "SP Rocket Artillery",
        };
        Assert.Equal(expected.Length, _catalogue.UnitNames.Count);
        foreach (var name in expected)
            Assert.Contains(name, _catalogue.UnitNames);
    }

    [Fact]
    public void EveryUnitResolvesForEveryLevelAndDoctrine()
    {
        var resolved = 0;
        foreach (var unit in _catalogue.UnitNames)
        {
            foreach (var level in _catalogue.DescribedLevels(unit))
            {
                foreach (var doctrine in Enum.GetValues<Doctrine>())
                {
                    var lookup = _catalogue.Resolve(unit, level, doctrine);
                    var found = Assert.IsType<CatalogueLookup.Found>(lookup);
                    Assert.True(found.Record.Hitpoints > 0, $"{unit} L{level} {doctrine} has no hitpoints");
                    resolved++;
                }
            }
        }
        Assert.True(resolved > 600, $"Expected a large resolved set, got {resolved}");
    }

    [Fact]
    public void AlliesRecordsAreObserved()
    {
        foreach (var unit in _catalogue.UnitNames)
        {
            foreach (var level in _catalogue.DescribedLevels(unit))
            {
                var record = _catalogue.Resolve(unit, level, Doctrine.Allies).RecordOrNull;
                Assert.NotNull(record);
                Assert.Equal(Provenance.Observed, record!.Provenance);
            }
        }
    }

    [Fact]
    public void DerivedDoctrinesAreNeverObserved()
    {
        foreach (var doctrine in new[] { Doctrine.Axis, Doctrine.Comintern, Doctrine.PanAsian })
        {
            foreach (var unit in _catalogue.UnitNames)
            {
                foreach (var level in _catalogue.DescribedLevels(unit))
                {
                    var record = _catalogue.Resolve(unit, level, doctrine).RecordOrNull;
                    if (record is null) continue;
                    Assert.Equal(Provenance.Estimated, record.Provenance);
                }
            }
        }
    }

    [Fact]
    public void EveryRecordHasAttackValues()
    {
        foreach (var record in _catalogue.Records)
        {
            var total = ArmorClassInfo.All.Sum(armor => record.Combat.AttackAgainst(armor));
            Assert.True(total > 0, $"{record.GenericName} L{record.Level} has no attack at all");
        }
    }

    [Fact]
    public void HitpointsIncreaseWithLevel()
    {
        foreach (var unit in _catalogue.UnitNames)
        {
            var levels = _catalogue.DescribedLevels(unit);
            if (levels.Count <= 1) continue;
            var records = levels
                .Select(level => _catalogue.Resolve(unit, level, Doctrine.Allies).RecordOrNull)
                .ToList();
            if (records.Any(record => record is null)) continue;
            for (var index = 1; index < records.Count; index++)
            {
                Assert.True(
                    records[index]!.Hitpoints >= records[index - 1]!.Hitpoints,
                    $"{unit}: level {records[index]!.Level} has fewer hitpoints than {records[index - 1]!.Level}");
            }
        }
    }

    [Fact]
    public void UnknownUnitIsReportedNotInvented()
    {
        var lookup = _catalogue.Resolve("Nonexistent Tank", 1, Doctrine.Allies);
        var unknown = Assert.IsType<CatalogueLookup.UnknownUnit>(lookup);
        Assert.Equal("Nonexistent Tank", unknown.Unit);
    }

    [Fact]
    public void UnpublishedLevelIsReportedNotInterpolated()
    {
        var lookup = _catalogue.Resolve("Infantry", 99, Doctrine.Allies);
        Assert.IsType<CatalogueLookup.LevelNotPublished>(lookup);
    }

    [Fact]
    public void DoctrineModifiersApplyToAllFour()
    {
        // Axis and Pan-Asian move Infantry hitpoints or terrain, Comintern
        // moves its production time and terrain. Which figure a doctrine moves
        // is the wiki's business; that the table reaches the catalogue for all
        // four, and that Allies — the transcribed base — is left exactly as it
        // is, is what this checks.
        static string Figures(UnitRecord record) => string.Join("|", new[]
        {
            $"hitpoints={record.Hitpoints.ToString("R", CultureInfo.InvariantCulture)}",
            $"damage={record.AverageDamage.ToString("R", CultureInfo.InvariantCulture)}",
            $"seconds={record.Production.MinTimeInSeconds.ToString("R", CultureInfo.InvariantCulture)}",
            string.Join(",", record.Production.Costs
                .OrderBy(cost => cost.Key)
                .Select(cost => $"{cost.Key}={cost.Value.ToString("R", CultureInfo.InvariantCulture)}")),
            string.Join(",", ArmorClassInfo.All.Select(armor =>
                $"{armor}={record.Combat.AttackAgainst(armor).ToString("R", CultureInfo.InvariantCulture)}"
                + $"/{record.Combat.DefenseAgainst(armor).ToString("R", CultureInfo.InvariantCulture)}")),
            string.Join(",", record.Terrain
                .OrderBy(effect => effect.Key)
                .Select(effect => $"{effect.Key}={effect.Value}")),
        });

        var baseRecord = _catalogue.Resolve("Infantry", 3, Doctrine.Allies).RecordOrNull;
        Assert.NotNull(baseRecord);

        foreach (var doctrine in Enum.GetValues<Doctrine>())
        {
            var variant = _catalogue.Resolve("Infantry", 3, doctrine).RecordOrNull;
            Assert.NotNull(variant);
            if (doctrine == Doctrine.Allies)
                Assert.Equal(Figures(baseRecord!), Figures(variant!));
            else
                Assert.NotEqual(Figures(baseRecord!), Figures(variant!));
        }
    }

    [Fact]
    public void CategoryLookupWorks()
    {
        Assert.Equal(UnitCategory.Infantry, _catalogue.CategoryOf("Infantry"));
        Assert.Equal(UnitCategory.Tanks, _catalogue.CategoryOf("Heavy Tank"));
        Assert.Equal(UnitCategory.Naval, _catalogue.CategoryOf("Battleship"));
        Assert.Equal(UnitCategory.Aircraft, _catalogue.CategoryOf("Interceptor"));
        Assert.Null(_catalogue.CategoryOf("Not A Unit"));
    }

    [Fact]
    public void DoctrineScaleRoundsToOneDecimal()
    {
        // Both engines round mid-calculation rather than at display time; if
        // that ever differed, the parity corpus would disagree on catalogue rows.
        Assert.Equal(70, DoctrineResolver.Scale(100, -30));
        Assert.Equal(115, DoctrineResolver.Scale(100, 15));
        Assert.Equal(100, DoctrineResolver.Scale(100, 0));
        Assert.Equal(0.5, DoctrineResolver.Scale(1, -50));
    }
}
