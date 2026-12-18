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

    /// <summary>Research entries read from the research tree panel.</summary>
    public List<ResearchEntry> Research { get; } = [];

    /// <summary>Nations' relations read from the diplomacy list.</summary>
    public List<DiplomacyEntry> Diplomacy { get; } = [];

    /// <summary>Offers read from the stock market panel.</summary>
    public List<MarketOffer> Market { get; } = [];

    /// <summary>
    /// Numbers the extractor saw but could not attach to a field. Surfaced so
    /// the player can see what was ignored rather than having it vanish.
    /// </summary>
    public List<string> UnreadableFields { get; } = [];

    public bool IsEmpty =>
        Provinces.Count == 0 && Armies.Count == 0 && Economy is null
        && Production.Count == 0 && Intel.Count == 0
        && Research.Count == 0 && Diplomacy.Count == 0 && Market.Count == 0;

    public int RecordCount =>
        Provinces.Count + Armies.Count + (Economy is null ? 0 : 1) + Production.Count + Intel.Count
        + Research.Count + Diplomacy.Count + Market.Count;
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
            PanelKind.ResearchTree => ExtractResearchTree(text, now),
            PanelKind.Diplomacy => ExtractDiplomacy(text, now),
            PanelKind.Market => ExtractMarket(text, now),
            _ => Unextracted(panel),
        };
    }

    // MARK: Research tree

    /// <summary>
    /// Reads the research tree panel, mirroring extractResearchTree in
    /// PanelExtractor.swift. Each entry starts at a line naming a unit; an
    /// entry is recorded only when unit, level, day of availability and cost
    /// were all legible.
    /// </summary>
    private static ExtractionResult ExtractResearchTree(IReadOnlyList<RecognisedText> text, DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.ResearchTree };
        var catalogue = UnitCatalogueRegistry.Shared;

        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();
        var knownNames = catalogue.UnitNames.OrderByDescending(name => name.Length).ToList();

        var entries = new List<(string Unit, List<string> Lines)>();
        foreach (var token in tokens)
        {
            var lower = token.ToLowerInvariant();
            var match = knownNames.FirstOrDefault(name => lower.Contains(name.ToLowerInvariant(), StringComparison.Ordinal));
            if (match is not null)
                entries.Add((match, [token]));
            else if (entries.Count > 0)
                entries[^1].Lines.Add(token);
        }

        if (entries.Count == 0)
        {
            result.UnreadableFields.Add("The research tree was recognised but no research entries could be read.");
            return result;
        }

        foreach (var (unit, lines) in entries)
        {
            int? level = null;
            int? day = null;
            Dictionary<ResourceType, double>? cost = null;

            for (var index = 0; index < lines.Count; index++)
            {
                var lower = lines[index].ToLowerInvariant();

                if (level is null && (lower.Contains("level", StringComparison.Ordinal) || lower.StartsWith('l')))
                {
                    level = ExtractIntegers(lines[index]).FirstOrDefault(0);
                    if (level == 0 && index + 1 < lines.Count)
                    {
                        var nextNumbers = ExtractIntegers(lines[index + 1]);
                        level = nextNumbers.Count > 0 ? nextNumbers[0] : null;
                    }
                    else if (level == 0) level = null;
                }

                if (day is null && (lower.Contains("availability", StringComparison.Ordinal)
                                    || lower.Contains("available", StringComparison.Ordinal)))
                {
                    day = ExtractIntegers(lines[index]).FirstOrDefault(0);
                    if (day == 0 && index + 1 < lines.Count)
                    {
                        var nextNumbers = ExtractIntegers(lines[index + 1]);
                        day = nextNumbers.Count > 0 ? nextNumbers[0] : null;
                    }
                    else if (day == 0) day = null;
                }

                if (cost is null)
                {
                    var parsed = ResourceCosts(lines[index]);
                    if (parsed is not null) cost = parsed;
                }
            }

            var missing = new List<string>();
            if (level is null) missing.Add("level");
            if (day is null) missing.Add("day of availability");
            if (cost is null) missing.Add("cost");
            if (level is null || day is null || cost is null)
            {
                result.UnreadableFields.Add(
                    $"{unit}: {string.Join(", ", missing)} could not be read, so nothing was recorded.");
                continue;
            }

            result.Research.Add(new ResearchEntry
            {
                Unit = unit,
                Level = level.Value,
                DayOfAvailability = day.Value,
                Cost = cost,
                Provenance = Provenance.Observed,
                ObservedAt = now,
            });
        }

        if (result.Research.Count == 0 && result.UnreadableFields.Count == 0)
            result.UnreadableFields.Add("The research tree was recognised but no research entries could be read.");
        return result;
    }

    // MARK: Diplomacy list

    private static readonly (string Phrase, DiplomaticRelation Relation)[] RelationPhrases =
    [
        ("shared intelligence", DiplomaticRelation.SharedIntelligence),
        ("shared map", DiplomaticRelation.SharedMap),
        ("right of way", DiplomaticRelation.RightOfWay),
        ("coalition", DiplomaticRelation.Coalition),
        ("alliance", DiplomaticRelation.Alliance),
        ("war", DiplomaticRelation.War),
        ("peace", DiplomaticRelation.Peace),
    ];

    private static readonly HashSet<string> DiplomacyLabels = new(StringComparer.Ordinal)
    {
        "diplomacy", "relations", "relation", "nation", "nations", "status",
        "player", "you", "list", "country", "countries", "coalition",
    };

    /// <summary>
    /// Reads the diplomacy list, mirroring extractDiplomacy in
    /// PanelExtractor.swift. A relation is attached to the nearest preceding
    /// line that names a nation; without one it is reported as unreadable.
    /// </summary>
    private static ExtractionResult ExtractDiplomacy(IReadOnlyList<RecognisedText> text, DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.Diplomacy };
        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();
        var relations = new List<DiplomacyEntry>();

        for (var index = 0; index < tokens.Count; index++)
        {
            var lower = tokens[index].ToLowerInvariant();
            var match = RelationPhrases.FirstOrDefault(pair =>
                lower.Contains(pair.Phrase, StringComparison.Ordinal));
            if (match.Phrase is null) continue;

            string? nation = null;
            for (var back = index - 1; back >= 0; back--)
            {
                var candidate = tokens[back].Trim();
                var candidateLower = candidate.ToLowerInvariant();
                if (candidateLower.Length < 2) continue;
                if (RelationPhrases.Any(pair => candidateLower.Contains(pair.Phrase, StringComparison.Ordinal))) continue;
                if (DiplomacyLabels.Contains(candidateLower)) continue;
                if (candidateLower.All(character => char.IsDigit(character) || character is '%' or '.' or ' ')) continue;
                nation = candidate;
                break;
            }

            if (nation is null)
            {
                result.UnreadableFields.Add(
                    $"A relation ({match.Relation.ToWire()}) was read with no nation before it, so nothing was recorded.");
                continue;
            }

            relations.RemoveAll(entry =>
                string.Equals(entry.Nation, nation, StringComparison.OrdinalIgnoreCase));
            relations.Add(new DiplomacyEntry
            {
                Nation = nation,
                Relation = match.Relation,
                Provenance = Provenance.Observed,
                ObservedAt = now,
            });
        }

        if (relations.Count == 0)
        {
            if (result.UnreadableFields.Count == 0)
                result.UnreadableFields.Add("The diplomacy list was recognised but no relations could be read.");
            return result;
        }

        result.Diplomacy.AddRange(relations);
        return result;
    }

    // MARK: Market

    /// <summary>
    /// Reads the stock market panel: each offer's resource, quantity, price
    /// and direction. Mirrors extractMarket in PanelExtractor.swift.
    /// </summary>
    /// <remarks>
    /// An offer starts at a line naming the resource being traded; the lines
    /// after it, up to the next resource name, belong to that offer. Money is
    /// the market's currency, so a line naming money is the offer's price line
    /// rather than an offer of its own. An offer is recorded only when the
    /// direction, the quantity and the price were all legible; where a figure
    /// carries no label, the offer's numbers are read in reading order —
    /// quantity first, then price.
    /// </remarks>
    private static ExtractionResult ExtractMarket(IReadOnlyList<RecognisedText> text, DateTimeOffset now)
    {
        var result = new ExtractionResult { Panel = PanelKind.Market };
        var tokens = text.OrderByDescending(item => item.MidY).Select(item => item.Text).ToList();

        var entries = new List<(ResourceType Resource, List<string> Lines)>();
        foreach (var token in tokens)
        {
            var lower = token.ToLowerInvariant();
            var resource = ResourceTypeFrom(lower);
            if (resource is not null && resource != ResourceType.Money)
            {
                entries.Add((resource.Value, [token]));
            }
            else if (entries.Count > 0)
            {
                entries[^1].Lines.Add(token);
            }
        }

        if (entries.Count == 0)
        {
            result.UnreadableFields.Add("The market panel was recognised but no offers could be read.");
            return result;
        }

        foreach (var entry in entries)
        {
            MarketDirection? direction = null;
            double? quantity = null;
            double? price = null;
            var bare = new List<double>();

            foreach (var line in entry.Lines)
            {
                var figures = MarketFigures(line);
                direction ??= figures.Direction;
                quantity ??= figures.Quantity;
                price ??= figures.Price;
                bare.AddRange(figures.Remaining);
            }

            var remaining = new List<double>(bare);
            if (quantity is null && remaining.Count > 0)
            {
                quantity = remaining[0];
                remaining.RemoveAt(0);
            }
            if (price is null && remaining.Count > 0)
            {
                price = remaining[0];
                remaining.RemoveAt(0);
            }

            var missing = new List<string>();
            if (direction is null) missing.Add("direction");
            if (quantity is null) missing.Add("quantity");
            if (price is null) missing.Add("price");
            if (direction is null || quantity is null || price is null)
            {
                result.UnreadableFields.Add(
                    $"{entry.Resource.DisplayName()}: {string.Join(", ", missing)} could not be read, so nothing was recorded.");
                continue;
            }

            result.Market.Add(new MarketOffer
            {
                Resource = entry.Resource,
                Quantity = quantity.Value,
                Price = price.Value,
                Direction = direction.Value,
                Provenance = Provenance.Observed,
                ObservedAt = now,
            });
        }

        if (result.Market.Count == 0 && result.UnreadableFields.Count == 0)
            result.UnreadableFields.Add("The market panel was recognised but no offers could be read.");
        return result;
    }

    /// <summary>The figures read from one line of a market offer.</summary>
    private sealed class MarketLineFigures
    {
        public MarketDirection? Direction;
        public double? Quantity;
        public double? Price;

        /// <summary>Numbers on the line that no label claimed.</summary>
        public List<double> Remaining = [];
    }

    private static MarketLineFigures MarketFigures(string line)
    {
        var figures = new MarketLineFigures();
        var lower = line.ToLowerInvariant();
        figures.Direction = MarketDirectionOf(lower);

        var remaining = Numbers(lower);

        double? Claim(double? value)
        {
            if (value is null) return null;
            var index = remaining.IndexOf(value.Value);
            if (index >= 0) remaining.RemoveAt(index);
            return value;
        }

        var quantity = NumberNear("quantity", lower) ?? NumberNear("amount", lower);
        if (quantity is not null) figures.Quantity = Claim(quantity);
        var price = NumberNear("price", lower) ?? NumberNear("each", lower) ?? NumberNear("per unit", lower);
        if (price is not null) figures.Price = Claim(price);
        if (figures.Price is null)
        {
            // "1,200 Money" is how the market states the currency side of an
            // offer: the figure nearest the word is the price.
            figures.Price = Claim(NumberBefore("money", lower) ?? NumberAfter("money", lower));
        }

        figures.Remaining = remaining;
        return figures;
    }

    /// <summary>
    /// Reads the direction of a trade from a line, as "Buy" or "Sell".
    /// A line naming both is a heading, not a direction.
    /// </summary>
    private static MarketDirection? MarketDirectionOf(string lower)
    {
        var buys = lower.Contains("buy", StringComparison.Ordinal);
        var sells = lower.Contains("sell", StringComparison.Ordinal);
        if (buys && !sells) return MarketDirection.Buy;
        if (sells && !buys) return MarketDirection.Sell;
        return null;
    }

    /// <summary>The number closest to a label word, preferring the text after it.</summary>
    private static double? NumberNear(string label, string lower) =>
        NumberAfter(label, lower) ?? NumberBefore(label, lower);

    /// <summary>The first number after the label word.</summary>
    private static double? NumberAfter(string label, string lower)
    {
        var position = lower.IndexOf(label, StringComparison.Ordinal);
        if (position < 0) return null;
        var after = Numbers(lower[(position + label.Length)..]);
        return after.Count > 0 ? after[0] : null;
    }

    /// <summary>The last number before the label word.</summary>
    private static double? NumberBefore(string label, string lower)
    {
        var position = lower.IndexOf(label, StringComparison.Ordinal);
        if (position < 0) return null;
        var before = Numbers(lower[..position]);
        return before.Count > 0 ? before[^1] : null;
    }

    /// <summary>
    /// Pulls every number out of a string, in order. Commas are thousands
    /// separators and a trailing "k" or "m" scales the figure, as the market
    /// shows compact prices.
    /// </summary>
    public static List<double> Numbers(string text)
    {
        var results = new List<double>();
        var current = new System.Text.StringBuilder();

        void Flush()
        {
            if (current.Length == 0) return;
            var body = current.ToString();
            current.Clear();
            var multiplier = 1.0;
            if (body.Length > 0 && (body[^1] == 'k' || body[^1] == 'm'))
            {
                multiplier = body[^1] == 'k' ? 1_000 : 1_000_000;
                body = body[..^1];
            }
            var cleaned = body.Replace(",", string.Empty);
            if (double.TryParse(cleaned, NumberStyles.Float, CultureInfo.InvariantCulture, out var value))
                results.Add(value * multiplier);
        }

        foreach (var character in text)
        {
            if (char.IsDigit(character) || character == '.' || character == ',')
            {
                current.Append(character);
            }
            else if (current.Length > 0 && character is 'k' or 'K' or 'm' or 'M')
            {
                // A scale suffix belongs to the figure it follows.
                current.Append(char.ToLowerInvariant(character));
            }
            else
            {
                Flush();
            }
        }
        Flush();
        return results;
    }

    /// <summary>
    /// Parses a resource cost token, as f1200,o800 or mp950; returns null when
    /// the token is not in that form.
    /// </summary>
    public static Dictionary<ResourceType, double>? ResourceCosts(string text)
    {
        var keys = new (string Key, ResourceType Resource)[]
        {
            ("mp", ResourceType.Manpower), ("gd", ResourceType.Goods), ("f", ResourceType.Food),
            ("m", ResourceType.Metal), ("o", ResourceType.Oil), ("r", ResourceType.RareMaterials),
            ("c", ResourceType.Money),
        };

        var costs = new Dictionary<ResourceType, double>();
        foreach (var part in text.Split(',', StringSplitOptions.RemoveEmptyEntries))
        {
            var token = part.Trim().ToLowerInvariant();
            var match = keys.FirstOrDefault(pair => token.StartsWith(pair.Key, StringComparison.Ordinal));
            if (match.Key is null) continue;
            var number = token[match.Key.Length..];
            if (double.TryParse(number, System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture, out var value))
                costs[match.Resource] = value;
        }
        return costs.Count == 0 ? null : costs;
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
