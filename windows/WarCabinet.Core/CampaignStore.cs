using System.Text.Json;
using System.Text.Json.Serialization;

namespace WarCabinet.Core;

/// <summary>
/// On-device persistence for campaigns, orders and settings on Windows.
/// </summary>
/// <remarks>
/// Everything lives in %LOCALAPPDATA%\WarCabinet as one JSON document per
/// campaign, mirroring the iPhone's Application Support layout. The file names
/// are the same, so a folder can be copied between machines, and the document
/// shape is the shared interchange format, so a campaign exported on one
/// platform imports on the other.
/// </remarks>
public sealed class CampaignStore
{
    public static CampaignStore Default { get; } = new(
        Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "WarCabinet"));

    private readonly string _root;

    /// <summary>The shared JSON options: camelCase keys, ISO-8601 dates.</summary>
    public static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Converters =
        {
            new InterchangeDateJsonConverter(),
            new InterchangeEnumJsonConverterFactory(),
            new JsonStringEnumConverter(JsonNamingPolicy.CamelCase),
        },
    };

    public CampaignStore(string root)
    {
        _root = root;
        Directory.CreateDirectory(CampaignsDirectory);
    }

    public string Root => _root;

    private string CampaignsDirectory => Path.Combine(_root, "Campaigns");

    private string CampaignPath(Guid id) => Path.Combine(CampaignsDirectory, $"{id:D}.json");

    private string OrdersPath(Guid id) => Path.Combine(CampaignsDirectory, $"{id:D}-orders.json");

    private string SettingsPath => Path.Combine(_root, "settings.json");

    // MARK: Campaigns

    public IReadOnlyList<Campaign> LoadCampaigns()
    {
        var result = new List<Campaign>();
        if (!Directory.Exists(CampaignsDirectory)) return result;

        foreach (var file in Directory.EnumerateFiles(CampaignsDirectory, "*.json"))
        {
            if (Path.GetFileName(file).Contains("-orders", StringComparison.Ordinal)) continue;
            try
            {
                var campaign = JsonSerializer.Deserialize<Campaign>(File.ReadAllText(file), Json);
                if (campaign is not null) result.Add(campaign);
            }
            catch (JsonException)
            {
                // A damaged file is skipped, not fatal: one bad round must not
                // hide the others.
            }
        }
        return result.OrderByDescending(campaign => campaign.UpdatedAt).ToList();
    }

    public void Save(Campaign campaign)
    {
        campaign.UpdatedAt = DateTimeOffset.UtcNow;
        File.WriteAllText(CampaignPath(campaign.Id), JsonSerializer.Serialize(campaign, Json));
    }

    public void Delete(Guid campaignId)
    {
        if (File.Exists(CampaignPath(campaignId))) File.Delete(CampaignPath(campaignId));
        if (File.Exists(OrdersPath(campaignId))) File.Delete(OrdersPath(campaignId));
    }

    // MARK: Orders

    public List<Order> LoadOrders(Guid campaignId)
    {
        var path = OrdersPath(campaignId);
        if (!File.Exists(path)) return [];
        try
        {
            return JsonSerializer.Deserialize<List<Order>>(File.ReadAllText(path), Json) ?? [];
        }
        catch (JsonException)
        {
            return [];
        }
    }

    public void SaveOrders(IEnumerable<Order> orders, Guid campaignId) =>
        File.WriteAllText(OrdersPath(campaignId), JsonSerializer.Serialize(orders.ToList(), Json));

    // MARK: Settings

    public AppSettings LoadSettings()
    {
        if (!File.Exists(SettingsPath)) return AppSettings.Default();
        try
        {
            return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(SettingsPath), Json)
                   ?? AppSettings.Default();
        }
        catch (JsonException)
        {
            return AppSettings.Default();
        }
    }

    public void Save(AppSettings settings) =>
        File.WriteAllText(SettingsPath, JsonSerializer.Serialize(settings, Json));

    // MARK: Interchange

    /// <summary>
    /// The portable form of a campaign, matching the iPhone's
    /// <c>InterchangeDocument</c> field for field.
    /// </summary>
    public string ExportDocument(Campaign campaign, IEnumerable<Order> orders) =>
        JsonSerializer.Serialize(
            new InterchangeDocument
            {
                SchemaVersion = InterchangeDocument.CurrentSchemaVersion,
                ExportedAt = DateTimeOffset.UtcNow,
                Campaign = campaign,
                Orders = orders.ToList(),
            },
            Json);

    public InterchangeDocument ImportDocument(string json)
    {
        int? schemaVersion = null;
        try
        {
            using var probe = JsonDocument.Parse(json);
            if (probe.RootElement.ValueKind != JsonValueKind.Object)
                throw new StoreException("The campaign file could not be read.");
            foreach (var property in probe.RootElement.EnumerateObject())
            {
                if (!string.Equals(property.Name, "schemaVersion", StringComparison.OrdinalIgnoreCase)) continue;
                if (property.Value.ValueKind != JsonValueKind.Number || !property.Value.TryGetInt32(out var declared) || declared < 0)
                    throw new StoreException("The campaign file has an invalid schema version.");
                schemaVersion = declared;
                break;
            }
        }
        catch (JsonException)
        {
            throw new StoreException("The campaign file could not be read.");
        }
        if (schemaVersion > InterchangeDocument.CurrentSchemaVersion)
            throw new StoreException(
                $"This campaign file was written by a newer version of War Cabinet (schema {schemaVersion}) and cannot be read.");

        try
        {
            var document = JsonSerializer.Deserialize<InterchangeDocument>(json, Json)
                           ?? throw new StoreException("The campaign file could not be read.");
            if (document.Campaign is null) throw new StoreException("The campaign file could not be read.");
            return document;
        }
        catch (JsonException)
        {
            throw new StoreException("The campaign file could not be read.");
        }
    }
}

public sealed class InterchangeDocument
{
    public const int CurrentSchemaVersion = 1;

    public int SchemaVersion { get; set; } = CurrentSchemaVersion;
    public DateTimeOffset ExportedAt { get; set; }
    public Campaign Campaign { get; set; } = new();
    public List<Order> Orders { get; set; } = [];
}

public sealed class StoreException : Exception
{
    public StoreException(string message) : base(message)
    {
    }
}
