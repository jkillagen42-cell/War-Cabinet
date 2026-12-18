using WarCabinet.Core;
using Xunit;

namespace WarCabinet.Core.Tests;

/// <summary>
/// Resolves the repository's shared files regardless of where the test runner
/// starts, so the suite works from an IDE, from <c>dotnet test</c> at the
/// solution root, and from CI.
/// </summary>
public static class RepoPaths
{
    public static string Root { get; } = FindRoot();

    public static string CataloguePath => Path.Combine(Root, "shared", "unit-catalogue.txt");

    public static string CorpusPath => Path.Combine(Root, "shared", "parity-corpus.json");

    private static string FindRoot()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null)
        {
            if (File.Exists(Path.Combine(directory.FullName, "shared", "unit-catalogue.txt")))
                return directory.FullName;
            directory = directory.Parent;
        }
        throw new InvalidOperationException(
            "Could not locate the repository root (no shared/unit-catalogue.txt above the test binary).");
    }
}

/// <summary>
/// Loads the catalogue once and registers it, mirroring the app's startup.
/// </summary>
public sealed class CatalogueFixture : IDisposable
{
    public UnitCatalogue Catalogue { get; }

    public CatalogueFixture()
    {
        Catalogue = UnitCatalogue.FromFile(RepoPaths.CataloguePath);
        UnitCatalogueRegistry.Initialise(Catalogue);
    }

    public void Dispose()
    {
    }
}

[CollectionDefinition("catalogue")]
public sealed class CatalogueCollection : ICollectionFixture<CatalogueFixture>
{
}
