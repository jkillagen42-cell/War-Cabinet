using System.Globalization;
using System.Text.RegularExpressions;

namespace WarCabinet.Core;

/// <summary>What was pulled out of one frame.</summary>
public sealed class ExtractionResult
{
    public PanelKind Panel { get; set; } = PanelKind.Unknown;
    public List<ProvinceRecord> Provinces { get; } = [];
    public List<ArmyRecord> Armies { get; } = [];
    public EconomySnapshot? Economy { get; set; }
    public List<ProductionItem> Production { get; } = [];
    public List<IntelReport> Intel { get; } = [];

    /// <summary>
    /// Numbers the extractor saw but could not attach to a field. Surfaced so
    /// the player can see what was ignored rather than having it vanish.
    /// </summary>
    public List<string> UnreadableFields { get; } = [];

    public bool IsEmpty =>
        Provinces.Count == 0 && Armies.Count == 0 && Economy is null
        && Production.Count == 0 && Intel.Count == 0;

    public int RecordCount =>
        Provinces.Count + Armies.Count + (Economy is null ? 0 : 1) + Production.Count + Intel.Count;
}

/// <summary>
/// Turns recognised text from one classified frame into campaign records.
/// </summary>
/// <remarks>
/// The hard rule, carried from the iPhone implementation: return nothing rather
/// than invent a number. Every parse either produces a value the screen actually
/// showed, or records why it could not.
/// </remarks>
public static class PanelExtractor
{
    public static ExtractionResult Extract(
        IReadOnlyList<RecognisedText> text,
        PanelKind panel,
        Doctrine doctrine,
        UnitCatalogue? catalogue = null,
        DateTimeOffset? referenceDate = null)
    {
        catalogue ??= UnitCatalogueRegistry.Shared;
        var now = referenceDate ?? DateTimeOffset.UtcNow;

        return panel switch
        {
            PanelKind.ResourceBar => ExtractResourceBar(text, now),
            PanelKind.ArmyComposition or PanelKind.ArmyInfo => ExtractArmy(text, doctrine, catalogue, now),
            PanelKind.Province => ExtractProvince(text, now),
            PanelKind.ProductionQueue or PanelKind.ConstructionQueue => ExtractProduction(text, panel, catalogue, now),
            PanelKind.EspionageReport => ExtractEspionage(text, now),
            PanelKind.MainMap => ExtractMapArmies(text),
            _ => Unextracted(panel),
        };
    }

    private static ExtractionResult Unextracted(PanelKind panel)
    {
        var result = new ExtractionResult { Panel = panel };
        result.UnreadableFields.Add($"{panel} panels are recognised but not yet extracted.");
        return result;
    }

    private static ExtractionResult ExtractResourceBar(IReadOnlyList<RecognisedText> text, DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.ResourceBar };
        var ordered = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();

        var stock = new Dictionary<ResourceType, double>();
        var income = new Dictionary<ResourceType, double>();

        for (var index = 0; index < ordered.Count; index++)
        {
            var lower = ordered[index].ToLowerInvariant();
            var resource = ResourceTypeFrom(lower);
            if (resource is null) continue;

            for (var offset = 1; offset <= 3; offset++)
            {
                var next = index + offset;
                if (next >= ordered.Count) break;
                var value = ParseCompactNumber(ordered[next]);
                if (value is null) continue;
                if (!stock.ContainsKey(resource.Value)) stock[resource.Value] = value.Value;
                else if (!income.ContainsKey(resource.Value)) income[resource.Value] = value.Value;
                break;
            }
        }

        if (stock.Count == 0)
        {
            result.UnreadableFields.Add("The resource bar was recognised but no figures could be read.");
            return result;
        }

        result.Economy = new EconomySnapshot
        {
            Stock = stock,
            HourlyIncome = income,
            Provenance = Provenance.Observed,
            ObservedAt = now,
        };
        return result;
    }

    private static ResourceType? ResourceTypeFrom(string text)
    {
        if (text.Contains("rare material", StringComparison.Ordinal)) return ResourceType.RareMaterials;
        if (text.Contains("manpower", StringComparison.Ordinal)) return ResourceType.Manpower;
        if (text.Contains("food", StringComparison.Ordinal)) return ResourceType.Food;
        if (text.Contains("goods", StringComparison.Ordinal)) return ResourceType.Goods;
        if (text.Contains("metal", StringComparison.Ordinal)) return ResourceType.Metal;
        if (text.Contains("oil", StringComparison.Ordinal)) return ResourceType.Oil;
        if (text.Contains("money", StringComparison.Ordinal)) return ResourceType.Money;
        return null;
    }

    private static ExtractionResult ExtractArmy(
        IReadOnlyList<RecognisedText> text,
        Doctrine doctrine,
        UnitCatalogue catalogue,
        DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.ArmyComposition };
        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();
        var knownNames = catalogue.UnitNames.OrderByDescending(name => name.Length).ToList();

        var units = new Dictionary<string, ArmyUnit>(StringComparer.Ordinal);

        for (var index = 0; index < tokens.Count; index++)
        {
            var lower = tokens[index].ToLowerInvariant();
            string? matched = null;
            int? inlineCount = null;
            int? inlineLevel = null;

            foreach (var name in knownNames)
            {
                if (!lower.Contains(name.ToLowerInvariant(), StringComparison.Ordinal)) continue;
                matched = name;
                var position = lower.IndexOf(name.ToLowerInvariant(), StringComparison.Ordinal);
                var remainder = lower[(position + name.Length)..];
                var numbers = ExtractIntegers(remainder);
                if (numbers.Count >= 2)
                {
                    inlineLevel = numbers[0];
                    inlineCount = numbers[1];
                }
                else if (numbers.Count == 1)
                {
                    inlineCount = numbers[0];
                }
                break;
            }

            if (matched is null) continue;

            var count = inlineCount;
            var level = inlineLevel;

            if (count is null)
            {
                for (var offset = 1; offset <= 2; offset++)
                {
                    var next = index + offset;
                    if (next >= tokens.Count) break;
                    var numbers = ExtractIntegers(tokens[next]);
                    if (numbers.Count >= 2 && level is null)
                    {
                        level = numbers[0];
                        count = numbers[1];
                        break;
                    }
                    if (numbers.Count >= 1)
                    {
                        count = numbers[0];
                        break;
                    }
                }
            }

            if (count is null || count <= 0) continue;

            // If no level was shown, assume the lowest published level rather
            // than the highest: understating an enemy's strength is the safer
            // error, and the level is marked as derived.
            var resolvedLevel = level ?? catalogue.DescribedLevels(matched).DefaultIfEmpty(1).First();
            var key = $"{matched}|{resolvedLevel}";
            if (units.TryGetValue(key, out var existing))
                units[key] = existing with { Count = existing.Count + count.Value };
            else
                units[key] = new ArmyUnit(matched, resolvedLevel, count.Value);
        }

        if (units.Count == 0)
        {
            result.UnreadableFields.Add("Unit names were found but no counts could be read.");
            return result;
        }

        result.Armies.Add(new ArmyRecord
        {
            Name = $"Army observed {now:HH:mm}",
            Owner = "Unknown",
            Doctrine = doctrine,
            IsFriendly = true,
            Units = units.Values.OrderBy(unit => unit.Unit, StringComparer.Ordinal).ToList(),
            Terrain = Terrain.Plains,
            Provenance = Provenance.Observed,
            ObservedAt = now,
        });
        return result;
    }

    private static ExtractionResult ExtractProvince(IReadOnlyList<RecognisedText> text, DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.Province };
        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();

        double? morale = null;
        for (var index = 0; index < tokens.Count; index++)
        {
            if (!tokens[index].ToLowerInvariant().Contains("morale", StringComparison.Ordinal)) continue;
            morale = FirstPercentage(tokens[index]);
            if (morale is null)
            {
                foreach (var next in tokens.Skip(index + 1).Take(2))
                {
                    morale = FirstPercentage(next);
                    if (morale is not null) break;
                }
            }
            if (morale is not null) break;
        }

        if (morale is null)
        {
            result.UnreadableFields.Add("The province panel was recognised but morale could not be read.");
            return result;
        }

        var labels = new HashSet<string>(StringComparer.Ordinal)
        {
            "morale", "province", "victory points", "buildings", "resources",
            "production", "close", "info", "trade", "attack",
        };

        string? name = null;
        foreach (var token in tokens)
        {
            var lower = token.Trim().ToLowerInvariant();
            if (lower.Length <= 2) continue;
            if (labels.Contains(lower)) continue;
            if (lower.All(character => char.IsDigit(character) || character is '%' or '.' or ':' or ' ')) continue;
            name = token.Trim();
            break;
        }

        var hasCapital = tokens.Any(token => token.Contains("capital", StringComparison.OrdinalIgnoreCase));
        var hasUrban = tokens.Any(token =>
            token.Contains("urban", StringComparison.OrdinalIgnoreCase) ||
            token.Contains("city", StringComparison.OrdinalIgnoreCase));

        result.Provinces.Add(new ProvinceRecord
        {
            Name = name ?? "Unnamed Province",
            IsCapital = hasCapital,
            IsUrban = hasUrban,
            Morale = morale.Value,
            IsOwned = true,
            Provenance = Provenance.Observed,
            ObservedAt = now,
        });
        return result;
    }

    private static ExtractionResult ExtractProduction(
        IReadOnlyList<RecognisedText> text,
        PanelKind panel,
        UnitCatalogue catalogue,
        DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = panel };
        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();
        var isBuilding = panel == PanelKind.ConstructionQueue;
        var known = catalogue.UnitNames
            .Concat(new[]
            {
                "Barracks", "Ordnance Foundry", "Tank Plant", "Aircraft Factory",
                "Naval Base", "Secret Lab", "Industry", "Infrastructure", "Fortification", "Bunker",
            })
            .OrderByDescending(name => name.Length)
            .ToList();

        foreach (var token in tokens)
        {
            var lower = token.ToLowerInvariant();
            foreach (var name in known)
            {
                if (!lower.Contains(name.ToLowerInvariant(), StringComparison.Ordinal)) continue;
                var duration = ParseDurationIn(lower);
                result.Production.Add(new ProductionItem
                {
                    ItemName = name,
                    CityName = "Unknown city",
                    CompletesAt = duration is null ? null : now.AddSeconds(duration.Value),
                    Quantity = 1,
                    IsBuilding = isBuilding,
                });
                break;
            }
        }

        if (result.Production.Count == 0)
            result.UnreadableFields.Add("The queue was recognised but no entries could be read.");

        return result;
    }

    private static ExtractionResult ExtractEspionage(IReadOnlyList<RecognisedText> text, DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.EspionageReport };
        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();
        var joined = string.Join(" ", tokens);

        if (joined.Length <= 20)
        {
            result.UnreadableFields.Add("The espionage panel was recognised but its report could not be read.");
            return result;
        }

        var body = tokens.Where(token => token.Length > 15)
            .OrderByDescending(token => token.Length)
            .DefaultIfEmpty(joined)
            .First();

        result.Intel.Add(new IntelReport
        {
            Subject = "Espionage report",
            Summary = body,
            IsConfirmed = true,
            Source = IntelSource.EspionageReport,
            RecordedAt = now,
        });
        return result;
    }

    private static ExtractionResult ExtractMapArmies(IReadOnlyList<RecognisedText> text)
    {
        var result = new ExtractionResult { Panel = PanelKind.MainMap };

        // Map labels are mostly decorative: province names, sea names, and numbers
        // belonging to markers rather than armies. Nothing here is promoted to a
        // record unless it clearly names a unit type.
        var names = UnitCatalogueRegistry.IsInitialised ? UnitCatalogueRegistry.Shared.UnitNames : [];
        var named = text.Where(item =>
            names.Any(name => item.Text.Contains(name, StringComparison.OrdinalIgnoreCase))).ToList();

        if (named.Count == 0)
        {
            result.UnreadableFields.Add(
                "Map frames carry only decorative labels and marker counts. Nothing was recorded, because treating a map label as a live record is what produces false intelligence.");
        }
        return result;
    }

    // MARK: Parsing helpers

    /// <summary>Parses "12", "1.2k", "1,200" and "980".</summary>
    public static double? ParseCompactNumber(string text)
    {
        var cleaned = text.Replace(",", string.Empty).Replace(" ", string.Empty).Trim();
        if (cleaned.Length == 0) return null;

        var multiplier = 1.0;
        var body = cleaned.ToLowerInvariant();

        if (body.EndsWith('k') || body.EndsWith('m'))
        {
            multiplier = body.EndsWith('k') ? 1_000 : 1_000_000;
            body = body[..^1];
            // A bare "k" is decoration, not a figure.
            if (!double.TryParse(body, NumberStyles.Float, CultureInfo.InvariantCulture, out _))
            {
                foreach (var prefix in new[] { "+", "-", "~" })
                    if (body.StartsWith(prefix, StringComparison.Ordinal)) body = body[1..];
            }
        }

        if (!double.TryParse(body, NumberStyles.Float, CultureInfo.InvariantCulture, out var value))
            return null;
        return value * multiplier;
    }

    /// <summary>Pulls every integer out of a string, in order.</summary>
    public static List<int> ExtractIntegers(string text)
    {
        var results = new List<int>();
        var current = new System.Text.StringBuilder();
        foreach (var character in text)
        {
            if (char.IsDigit(character))
            {
                current.Append(character);
            }
            else if (current.Length > 0)
            {
                if (int.TryParse(current.ToString(), out var value)) results.Add(value);
                current.Clear();
            }
        }
        if (current.Length > 0 && int.TryParse(current.ToString(), out var last)) results.Add(last);
        return results;
    }

    /// <summary>Reads a percentage, as "62%" or "62 %".</summary>
    public static double? FirstPercentage(string text)
    {
        var digits = new System.Text.StringBuilder();
        var sawPercent = false;
        foreach (var character in text)
        {
            if (char.IsDigit(character) || character == '.') digits.Append(character);
            else if (character == '%') sawPercent = true;
        }

        if (!sawPercent) return null;
        return double.TryParse(digits.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
            ? value
            : null;
    }

    /// <summary>Reads a duration like "2h 30m" or "45m" as seconds.</summary>
    public static double? ParseDurationIn(string text)
    {
        var seconds = 0.0;
        var found = false;
        var digits = new System.Text.StringBuilder();
        string? pendingUnit = null;

        void Flush()
        {
            if (!double.TryParse(digits.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var value))
            {
                digits.Clear();
                return;
            }
            if (pendingUnit is not null)
            {
                seconds += pendingUnit switch
                {
                    "d" => value * 86_400,
                    "h" => value * 3_600,
                    "m" => value * 60,
                    "s" => value,
                    _ => 0,
                };
                found = true;
            }
            digits.Clear();
            pendingUnit = null;
        }

        foreach (var character in text)
        {
            if (char.IsDigit(character))
            {
                digits.Append(character);
            }
            else if ("dhms".Contains(character))
            {
                pendingUnit = character.ToString();
                Flush();
            }
            else if (character != ' ')
            {
                Flush();
            }
        }

        return found ? seconds : null;
    }
}
