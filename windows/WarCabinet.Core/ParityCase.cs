namespace WarCabinet.Core;

/// <summary>
/// One named set of values both engines must compute identically.
/// </summary>
/// <remarks>
/// The corpus is a flat map of name to number rather than a typed tree. That is
/// deliberate: a shared schema would have to be re-specified in two languages
/// and would drift, whereas a map of dotted keys can be produced by whichever
/// engine is generating and compared mechanically by the other. A mismatch
/// names the exact field that diverged.
/// </remarks>
public sealed class ParityCase
{
    public string Id { get; set; } = "";

    /// <summary>The family this case belongs to: catalogue, potential, battle, random, simulation.</summary>
    public string Kind { get; set; } = "";

    public Dictionary<string, double> Values { get; set; } = [];
}

/// <summary>The wire shape of the parity corpus file.</summary>
public sealed class ParityCorpus
{
    public int SchemaVersion { get; set; } = 1;
    public string GeneratedBy { get; set; } = "";
    public string GeneratedAt { get; set; } = "";
    public List<ParityCase> Cases { get; set; } = [];
}
