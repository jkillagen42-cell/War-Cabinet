using System.Text.Json;
using WarCabinet.Core;
using Xunit;

namespace WarCabinet.Core.Tests;

/// <summary>
/// Cross-platform parity: the C# engine must reproduce every value the Swift
/// engine produced in <c>shared/parity-corpus.json</c>.
/// </summary>
/// <remarks>
/// This is the test that makes the cross-platform claim mean something. It has
/// already earned its keep: it caught a genuine porting bug where each side's
/// outgoing damage was weighted by the wrong army's composition, which only
/// showed up several rounds into a naval battle once the two fleets had taken
/// different losses. Without it, Windows and the iPhone would have given
/// different advice from identical evidence and nobody would have noticed.
/// </remarks>
[Collection("catalogue")]
public sealed class ParityTests
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
    };

    private readonly UnitCatalogue _catalogue;

    public ParityTests(CatalogueFixture fixture)
    {
        _catalogue = fixture.Catalogue;
    }

    [Fact]
    public void EveryCorpusValueMatches()
    {
        Assert.True(File.Exists(RepoPaths.CorpusPath),
            "shared/parity-corpus.json is missing; generate it with tools/verify/ParityEmit.swift");

        var corpus = JsonSerializer.Deserialize<ParityCorpus>(
            File.ReadAllText(RepoPaths.CorpusPath), JsonOptions);
        Assert.NotNull(corpus);
        Assert.NotEmpty(corpus!.Cases);

        var actual = ParityCases.CatalogueCases(_catalogue);
        var actualById = actual.ToDictionary(item => item.Id, StringComparer.Ordinal);

        var failures = new List<string>();
        var compared = 0;

        foreach (var expected in corpus.Cases)
        {
            if (!actualById.TryGetValue(expected.Id, out var found))
            {
                failures.Add($"missing case: {expected.Id}");
                continue;
            }

            foreach (var (key, expectedValue) in expected.Values)
            {
                compared++;
                if (!found.Values.TryGetValue(key, out var actualValue))
                {
                    failures.Add($"{expected.Id}: missing {key}");
                    continue;
                }
                if (double.IsNaN(expectedValue) && double.IsNaN(actualValue)) continue;
                var delta = Math.Abs(expectedValue - actualValue);
                if (delta > 1e-9)
                    failures.Add($"{expected.Id}: {key} expected {expectedValue:R} got {actualValue:R}");
            }

            foreach (var key in found.Values.Keys)
            {
                if (!expected.Values.ContainsKey(key)) failures.Add($"{expected.Id}: extra {key}");
            }
        }

        var expectedIds = corpus.Cases.Select(item => item.Id).ToHashSet(StringComparer.Ordinal);
        foreach (var id in actualById.Keys)
            if (!expectedIds.Contains(id)) failures.Add($"unexpected extra case: {id}");

        Assert.True(failures.Count == 0,
            $"{failures.Count} parity mismatches (of {compared} values):{Environment.NewLine}"
            + string.Join(Environment.NewLine, failures.Take(25)));

        Assert.True(compared > 30000, $"Expected a large comparison set, compared {compared}");
    }

    [Fact]
    public void CorpusCoversEveryFamily()
    {
        var corpus = JsonSerializer.Deserialize<ParityCorpus>(
            File.ReadAllText(RepoPaths.CorpusPath), JsonOptions)!;
        var kinds = corpus.Cases.Select(item => item.Kind).ToHashSet(StringComparer.Ordinal);

        // A corpus missing a family would silently stop checking that layer.
        Assert.Contains("catalogue", kinds);
        Assert.Contains("potential", kinds);
        Assert.Contains("battle", kinds);
        Assert.Contains("random", kinds);
        Assert.Contains("simulation", kinds);
        Assert.Contains("cabinet", kinds);
    }

    [Fact]
    public void CabinetAgreesOnEveryReferenceCampaign()
    {
        var corpus = JsonSerializer.Deserialize<ParityCorpus>(
            File.ReadAllText(RepoPaths.CorpusPath), JsonOptions)!;
        var expected = corpus.Cases
            .Where(item => item.Kind == "cabinet")
            .ToDictionary(item => item.Id, StringComparer.Ordinal);

        Assert.NotEmpty(expected);

        // Re-derive each cabinet case from the campaign of the same name, which
        // proves the campaign fixtures themselves match as well as the output.
        var byName = ParityCases.ReferenceCampaigns()
            .ToDictionary(campaign => $"cabinet|{campaign.Name}", StringComparer.Ordinal);

        foreach (var (id, expectedCase) in expected)
        {
            Assert.True(byName.ContainsKey(id), $"No reference campaign for {id}");
            var actual = ParityCases.CabinetCase(byName[id]);

            foreach (var (key, expectedValue) in expectedCase.Values)
            {
                Assert.True(actual.Values.ContainsKey(key), $"{id}: missing {key}");
                Assert.True(Math.Abs(actual.Values[key] - expectedValue) < 1e-9,
                    $"{id}: {key} expected {expectedValue} got {actual.Values[key]}");
            }
        }
    }
}
