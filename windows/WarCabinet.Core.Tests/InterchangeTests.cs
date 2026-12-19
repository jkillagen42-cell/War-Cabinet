using System.Text.Json;
using WarCabinet.Core;
using Xunit;

namespace WarCabinet.Core.Tests;

public sealed class InterchangeTests
{
    [Fact]
    public void ExportUsesTheNativeWireShapeAndEnumLabels()
    {
        var store = new CampaignStore(Path.Combine(Path.GetTempPath(), $"WarCabinet-{Guid.NewGuid():N}"));
        var campaign = Campaign.Create("Pan-Asian Round", Doctrine.PanAsian);
        campaign.Armies.Add(new ArmyRecord
        {
            Name = "Fleet", Doctrine = Doctrine.PanAsian, Terrain = Terrain.EnemyTerritory,
        });
        campaign.Economy.Stock[ResourceType.RareMaterials] = 125;
        var order = new Order
        {
            Title = "Advance",
            Department = Department.Army,
            Objective = "Advance north",
            DedupeKey = "advance.north",
            CampaignId = campaign.Id,
            Status = OrderStatus.InProgress,
            Outcome = OrderOutcome.NotAchieved,
        };
        order.RequiredResources[ResourceType.RareMaterials] = 10;

        var json = store.ExportDocument(campaign, [order]);
        using var parsed = JsonDocument.Parse(json);
        var root = parsed.RootElement;
        var exportedCampaign = root.GetProperty("campaign");
        var exportedOrder = root.GetProperty("orders")[0];

        Assert.Equal(1, root.GetProperty("schemaVersion").GetInt32());
        Assert.True(root.TryGetProperty("exportedAt", out _));
        Assert.Equal("Pan-Asian", exportedCampaign.GetProperty("nation").GetProperty("doctrine").GetString());
        Assert.Equal("Pan-Asian", exportedCampaign.GetProperty("armies")[0].GetProperty("doctrine").GetString());
        Assert.Equal("enemyTerritory", exportedCampaign.GetProperty("armies")[0].GetProperty("terrain").GetString());
        Assert.Equal(125d, exportedCampaign.GetProperty("economy").GetProperty("stock").GetProperty("rareMaterials").GetDouble());
        Assert.Equal("Army Command", exportedOrder.GetProperty("department").GetString());
        Assert.Equal("In Progress", exportedOrder.GetProperty("status").GetString());
        Assert.Equal("Not Achieved", exportedOrder.GetProperty("outcome").GetString());
        Assert.Equal(campaign.Id.ToString(), exportedOrder.GetProperty("campaignID").GetString());
        Assert.False(exportedOrder.TryGetProperty("campaignId", out _));
        Assert.Matches(@"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$", root.GetProperty("exportedAt").GetString());
        Assert.False(exportedOrder.TryGetProperty("confidenceBand", out _));
        Assert.False(exportedCampaign.TryGetProperty("friendlyArmies", out _));
        Assert.False(exportedCampaign.GetProperty("provinces").EnumerateArray().Any());

        var imported = store.ImportDocument(json);
        Assert.Equal(Doctrine.PanAsian, imported.Campaign.Nation.Doctrine);
        Assert.Equal(OrderStatus.InProgress, imported.Orders[0].Status);
        Assert.Equal(OrderOutcome.NotAchieved, imported.Orders[0].Outcome);
        Assert.Equal(campaign.Id, imported.Orders[0].CampaignId);
    }

    [Fact]
    public void ImportsPreviousCamelCaseFilesAndLeavesMissingCollectionsEmpty()
    {
        const string json = """
            {
              "schemaVersion": 1,
              "exportedAt": "2024-01-01T00:00:00Z",
              "campaign": {
                "id": "11111111-1111-4111-8111-111111111111",
                "name": "Older Round",
                "nation": { "doctrine": "panAsian" }
              },
              "orders": [{
                "id": "22222222-2222-4222-8222-222222222222",
                "campaignId": "11111111-1111-4111-8111-111111111111",
                "department": "army",
                "status": "inProgress",
                "outcome": "notAchieved"
              }]
            }
            """;
        var store = new CampaignStore(Path.Combine(Path.GetTempPath(), $"WarCabinet-{Guid.NewGuid():N}"));

        var imported = store.ImportDocument(json);

        Assert.Equal(Doctrine.PanAsian, imported.Campaign.Nation.Doctrine);
        Assert.Empty(imported.Campaign.Provinces);
        Assert.Empty(imported.Campaign.Armies);
        Assert.Empty(imported.Campaign.Research);
        Assert.Empty(imported.Campaign.Diplomacy);
        Assert.Empty(imported.Orders[0].GuidedSteps);
        Assert.Equal(Guid.Parse("11111111-1111-4111-8111-111111111111"), imported.Orders[0].CampaignId);
        Assert.Equal(Department.Army, imported.Orders[0].Department);
        Assert.Equal(OrderStatus.InProgress, imported.Orders[0].Status);
        Assert.Equal(OrderOutcome.NotAchieved, imported.Orders[0].Outcome);

    }

    [Fact]
    public void RejectsNewerInterchangeSchemasWithAPlainMessage()
    {
        var store = new CampaignStore(Path.Combine(Path.GetTempPath(), $"WarCabinet-{Guid.NewGuid():N}"));
        var error = Assert.Throws<StoreException>(() => store.ImportDocument("""
            { "schemaVersion": 2, "exportedAt": "2024-01-01T00:00:00Z", "campaign": {}, "orders": [] }
            """));

        Assert.Contains("newer version", error.Message);
        Assert.Contains("schema 2", error.Message);
    }
}
