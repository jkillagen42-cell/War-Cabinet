using WarCabinet.Core;
using Xunit;

namespace WarCabinet.Core.Tests;

/// <summary>
/// The cabinet, the order state machine, and the rules shared by the generals.
/// </summary>
[Collection("catalogue")]
public sealed class CabinetTests
{
    private static Campaign SampleCampaign()
    {
        var campaign = Campaign.Create("Test Round");
        campaign.Nation.DayOfGame = 10;
        campaign.Nation.Doctrine = Doctrine.Allies;
        campaign.Provinces =
        [
            new ProvinceRecord
            {
                Name = "Bavaria", IsCapital = true, IsUrban = true, Morale = 62,
                Produces = ResourceType.Food, Terrain = Terrain.Plains, IsOwned = true,
                Provenance = Provenance.Observed,
            },
            new ProvinceRecord
            {
                Name = "Saxony", IsUrban = true, Morale = 30, Produces = ResourceType.Metal,
                Terrain = Terrain.Urban, IsOwned = true, Provenance = Provenance.Observed,
            },
        ];
        campaign.Armies =
        [
            new ArmyRecord
            {
                Name = "1st Army", Doctrine = Doctrine.Allies, IsFriendly = true,
                Units = [new ArmyUnit("Infantry", 2, 10)], ProvinceName = "Saxony",
                Provenance = Provenance.Observed,
            },
        ];
        return campaign;
    }

    [Fact]
    public void CabinetProducesFindings()
    {
        Assert.NotEmpty(Cabinet.Convene(SampleCampaign()).Findings);
    }

    [Fact]
    public void CabinetDetectsCriticalMorale()
    {
        var briefing = Cabinet.Convene(SampleCampaign());
        Assert.Contains(briefing.Findings, finding =>
            finding.Title.Contains("Saxony") && finding.Title.Contains("morale"));
    }

    [Fact]
    public void CabinetNotesMissingObjectives()
    {
        var campaign = SampleCampaign();
        campaign.Objectives = [];
        Assert.Contains(Cabinet.Convene(campaign).Findings,
            finding => finding.Title.Contains("No campaign objective"));
    }

    [Fact]
    public void ObjectivesSilenceTheWarning()
    {
        var campaign = SampleCampaign();
        campaign.Objectives = ["Hold the line"];
        Assert.DoesNotContain(Cabinet.Convene(campaign).Findings,
            finding => finding.Title.Contains("No campaign objective"));
    }

    [Fact]
    public void CabinetReportsUnknownDiplomacy()
    {
        Assert.Contains(Cabinet.Convene(SampleCampaign()).Findings,
            finding => finding.Department == Department.Diplomacy);
    }

    [Fact]
    public void EmptyCampaignStillBriefed()
    {
        Assert.NotEmpty(Cabinet.Convene(Campaign.Create("Empty")).Findings);
    }

    [Fact]
    public void DraftingRespectsEmergencyStop()
    {
        var briefing = Cabinet.Convene(SampleCampaign());
        var settings = AppSettings.Default();
        settings.EmergencyStopEngaged = true;

        Assert.Empty(Cabinet.DraftOrders(briefing, [], settings));
    }

    [Fact]
    public void DraftingProducesOrdersWhenReleased()
    {
        var briefing = Cabinet.Convene(SampleCampaign());
        Assert.NotEmpty(Cabinet.DraftOrders(briefing, [], AppSettings.Default()));
    }

    [Fact]
    public void DraftingDoesNotDuplicate()
    {
        var briefing = Cabinet.Convene(SampleCampaign());
        var first = Cabinet.DraftOrders(briefing, [], AppSettings.Default());
        var second = Cabinet.DraftOrders(briefing, first, AppSettings.Default());
        Assert.Empty(second);
    }

    [Fact]
    public void RejectedOrderCanBeRaisedAgain()
    {
        var briefing = Cabinet.Convene(SampleCampaign());
        var first = Cabinet.DraftOrders(briefing, [], AppSettings.Default());
        first[0].Status = OrderStatus.Rejected;

        var second = Cabinet.DraftOrders(briefing, first, AppSettings.Default());
        Assert.Contains(second, order => order.DedupeKey == first[0].DedupeKey);
    }

    [Fact]
    public void DraftedOrdersCarryEverythingNeeded()
    {
        var briefing = Cabinet.Convene(SampleCampaign());
        foreach (var order in Cabinet.DraftOrders(briefing, [], AppSettings.Default()))
        {
            Assert.False(string.IsNullOrEmpty(order.Objective), $"{order.Title} has no objective");
            Assert.False(string.IsNullOrEmpty(order.Reasoning), $"{order.Title} has no reasoning");
            Assert.False(string.IsNullOrEmpty(order.Risk), $"{order.Title} does not state its risk");
            Assert.InRange(order.Confidence, 0, 1);
            Assert.NotEmpty(order.GuidedSteps);
            Assert.NotNull(order.ExpiresAt);
            Assert.Equal(OrderStatus.Pending, order.Status);
        }
    }

    [Fact]
    public void DraftedOrdersAreStampedWithTheCampaign()
    {
        var campaign = SampleCampaign();
        var briefing = Cabinet.Convene(campaign);
        foreach (var order in Cabinet.DraftOrders(briefing, [], AppSettings.Default()))
            Assert.Equal(campaign.Id, order.CampaignId);
    }

    [Fact]
    public void BriefingIsDeterministic()
    {
        var campaign = SampleCampaign();
        var first = Cabinet.Convene(campaign);
        var second = Cabinet.Convene(campaign);
        Assert.Equal(first.Findings.Count, second.Findings.Count);
        Assert.Equal(first.NationalStatus, second.NationalStatus);
    }

    [Fact]
    public void ConflictsComeWithAResolution()
    {
        foreach (var conflict in Cabinet.Convene(Campaign.Create("Empty")).Conflicts)
        {
            Assert.True(conflict.Departments.Count >= 2);
            Assert.False(string.IsNullOrEmpty(conflict.Resolution));
        }
    }

    [Fact]
    public void DepartmentsAreComplete()
    {
        Assert.Equal(11, DepartmentInfo.All.Length);
        foreach (var department in DepartmentInfo.All)
        {
            Assert.False(string.IsNullOrEmpty(department.Remit()));
            Assert.False(string.IsNullOrEmpty(department.ShortTitle()));
        }
        Assert.False(Department.Intelligence.CanProposeOrders());
        Assert.True(Department.Army.CanProposeOrders());
    }
}

/// <summary>The shared thresholds and arithmetic.</summary>
public sealed class StrategyRulesTests
{
    [Fact]
    public void WorstStatusWins()
    {
        Assert.Equal(OperationalStatus.Caution,
            StrategyRules.Worst([OperationalStatus.Sound, OperationalStatus.Caution]));
        Assert.Equal(OperationalStatus.Critical,
            StrategyRules.Worst([OperationalStatus.Caution, OperationalStatus.Critical]));
        Assert.Equal(OperationalStatus.Sound,
            StrategyRules.Worst([OperationalStatus.Sound, OperationalStatus.Unknown]));
        Assert.Equal(OperationalStatus.Unknown, StrategyRules.Worst([]));
    }

    [Fact]
    public void FreshnessThreshold()
    {
        Assert.True(StrategyRules.IsFresh(DateTimeOffset.UtcNow));
        Assert.False(StrategyRules.IsFresh(DateTimeOffset.UtcNow.AddDays(-1)));
    }

    [Fact]
    public void HoursRemainingArithmetic()
    {
        Assert.Equal(12, StrategyRules.HoursRemaining(1200, 100));
        Assert.Null(StrategyRules.HoursRemaining(1200, 0));
        Assert.Null(StrategyRules.HoursRemaining(null, 100));
    }

    [Fact]
    public void TerrainLabel()
    {
        Assert.Equal("+50%", StrategyRules.TerrainLabel(0.5));
        Assert.Equal("-50%", StrategyRules.TerrainLabel(-0.5));
        Assert.Equal("no bonus", StrategyRules.TerrainLabel(null));
    }
}

/// <summary>The order model's own rules.</summary>
public sealed class OrderTests
{
    private static Order NewOrder(
        double confidence = 0.5, int estimatedMinutes = 0, string dedupeKey = "k") =>
        new()
        {
            Title = "Test",
            Department = Department.Army,
            Objective = "Do the thing",
            DedupeKey = dedupeKey,
            Confidence = confidence,
            EstimatedMinutes = estimatedMinutes,
        };

    [Fact]
    public void NewOrderIsPending()
    {
        var order = NewOrder();
        Assert.Equal(OrderStatus.Pending, order.Status);
        Assert.Null(order.CommanderNote);
        Assert.Null(order.CampaignId);
    }

    [Theory]
    [InlineData(5.0, ConfidenceBand.High)]
    [InlineData(-2.0, ConfidenceBand.Low)]
    public void ConfidenceBandsMap(double confidence, ConfidenceBand expected)
    {
        Assert.Equal(expected, NewOrder(Math.Clamp(confidence, 0, 1)).ConfidenceBand);
    }

    [Fact]
    public void ExpiryIsDetected()
    {
        var order = NewOrder();
        order.ExpiresAt = DateTimeOffset.UtcNow.AddSeconds(-60);
        Assert.True(order.IsExpired());
        order.ExpiresAt = DateTimeOffset.UtcNow.AddSeconds(60);
        Assert.False(order.IsExpired());
        order.ExpiresAt = null;
        Assert.False(order.IsExpired());
    }

    [Theory]
    [InlineData(0, "Immediate")]
    [InlineData(45, "45m")]
    [InlineData(120, "2h")]
    [InlineData(150, "2h 30m")]
    public void DurationFormatting(int minutes, string expected)
    {
        Assert.Equal(expected, NewOrder(estimatedMinutes: minutes).EstimatedDuration);
    }

    [Fact]
    public void EveryStatusHasASection()
    {
        Assert.Equal(8, OrderStatusInfo.InboxSections.Length);
        Assert.Contains(OrderStatus.Pending, OrderStatusInfo.InboxSections);
        Assert.Contains(OrderStatus.AwaitingInformation, OrderStatusInfo.InboxSections);
    }

    [Fact]
    public void OpenAndDecidedAreExclusive()
    {
        foreach (var status in Enum.GetValues<OrderStatus>())
            Assert.False(status.IsOpen() && status.IsDecided(),
                $"{status} cannot be both open and decided");
    }
}
