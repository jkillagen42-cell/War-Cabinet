using System.Text.Json;
using System.Text.Json.Serialization;
using WarCabinet.Core;

// Generates or verifies the cross-platform parity corpus.
//
//   dotnet run --project tools/ParityTool -- emit  <catalogue> <out.json>
//   dotnet run --project tools/ParityTool -- verify <catalogue> <corpus.json>
//
// The corpus is generated from the Swift engine (tools/verify/ParityEmit.swift)
// and must be reproduced exactly by the C# engine. "Exactly" means every
// numeric value matches to within 1e-9, which is what allows a battle computed
// on the phone to mean the same thing on the desktop.

if (args.Length < 1)
{
    Console.Error.WriteLine("usage: ParityTool emit|verify <catalogue> <corpus>");
    return 2;
}

var mode = args[0];
if (args.Length < 3)
{
    Console.Error.WriteLine("usage: ParityTool emit|verify <catalogue> <corpus>");
    return 2;
}

var cataloguePath = args[1];
var corpusPath = args[2];

UnitCatalogueRegistry.Initialise(cataloguePath);
var catalogue = UnitCatalogueRegistry.Shared;

Console.WriteLine($"Catalogue: {catalogue.Records.Count} records, {catalogue.UnitNames.Count} unit types");

var cases = ParityCases.CatalogueCases(catalogue);

switch (mode)
{
    case "emit":
    {
        var corpus = new ParityCorpus
        {
            GeneratedBy = "WarCabinet.Core (C#)",
            GeneratedAt = DateTimeOffset.UtcNow.ToString("O"),
            Cases = cases,
        };
        var json = JsonSerializer.Serialize(corpus, CorpusJson.Options);
        File.WriteAllText(corpusPath, json);
        Console.WriteLine($"Wrote {cases.Count} cases to {corpusPath}");
        return 0;
    }
    case "verify":
    {
        var json = File.ReadAllText(corpusPath);
        var expected = JsonSerializer.Deserialize<ParityCorpus>(json, CorpusJson.Options)
                       ?? throw new InvalidOperationException("Corpus could not be read");
        var expectedCases = expected.Cases;

        var failures = new List<string>();
        var checkedValues = 0;

        // Index the expected cases by id, so a case present in one corpus and
        // missing from the other is a failure rather than being skipped.
        var actualById = cases.ToDictionary(c => c.Id, StringComparer.Ordinal);
        var expectedById = expectedCases.ToDictionary(c => c.Id, StringComparer.Ordinal);

        foreach (var expectedCase in expectedCases)
        {
            if (!actualById.TryGetValue(expectedCase.Id, out var actual))
            {
                failures.Add($"missing case: {expectedCase.Id}");
                continue;
            }

            var diffs = CompareValues(expectedCase.Values, actual.Values, expectedCase.Id);
            checkedValues += expectedCase.Values.Count;
            failures.AddRange(diffs);
        }

        foreach (var actual in cases)
        {
            if (!expectedById.ContainsKey(actual.Id))
                failures.Add($"unexpected extra case: {actual.Id}");
        }

        // Also assert every catalogue record matched, which is a stronger
        // statement than the per-case comparison alone.
        var catalogueFailures = ParityCases.VerifyCatalogue(catalogue, expectedCases);
        failures.AddRange(catalogueFailures);
        checkedValues += catalogue.Records.Count * 3;

        if (failures.Count > 0)
        {
            Console.Error.WriteLine($"PARITY FAILED — {failures.Count} mismatches");
            foreach (var failure in failures.Take(40)) Console.Error.WriteLine("  " + failure);
            if (failures.Count > 40) Console.Error.WriteLine($"  ... and {failures.Count - 40} more");
            return 1;
        }

        Console.WriteLine($"PARITY OK — {expectedCases.Count} cases, {checkedValues} values compared");
        return 0;
    }
    default:
        Console.Error.WriteLine($"unknown mode '{mode}'");
        return 2;
}

static List<string> CompareValues(
    Dictionary<string, double> expected,
    Dictionary<string, double> actual,
    string caseId)
{
    var failures = new List<string>();
    const double tolerance = 1e-9;

    foreach (var (key, expectedValue) in expected)
    {
        if (!actual.TryGetValue(key, out var actualValue))
        {
            failures.Add($"{caseId}: missing {key}");
            continue;
        }
        if (double.IsNaN(expectedValue) && double.IsNaN(actualValue)) continue;
        var delta = Math.Abs(expectedValue - actualValue);
        if (delta > tolerance)
            failures.Add($"{caseId}: {key} expected {expectedValue:R} got {actualValue:R} (Δ{delta:R})");
    }

    foreach (var key in actual.Keys)
    {
        if (!expected.ContainsKey(key)) failures.Add($"{caseId}: extra {key}");
    }

    return failures;
}

internal static class CorpusJson
{
    public static readonly JsonSerializerOptions Options = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.Never,
    };
}
