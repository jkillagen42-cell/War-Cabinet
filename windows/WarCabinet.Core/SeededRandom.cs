namespace WarCabinet.Core;

/// <summary>
/// A small, fast, reproducible generator.
/// </summary>
/// <remarks>
/// Determinism matters: a battle the player is shown must be re-runnable, and a
/// Monte Carlo run must be repeatable from its seed. This is an exact port of
/// SeededRandom.swift — the same seed must produce the same sequence on both
/// platforms, or a battle simulated on the phone would not match the same
/// battle simulated on the desktop.
/// </remarks>
public struct SeededRandom
{
    private ulong _state;

    public SeededRandom(ulong seed)
    {
        // A zero seed would stick at zero for a plain xorshift.
        _state = seed == 0 ? 0x9E3779B97F4A7C15UL : seed;
    }

    public ulong Next()
    {
        _state ^= _state << 13;
        _state ^= _state >> 7;
        _state ^= _state << 17;
        return _state;
    }

    /// <summary>A double in 0..&lt;1.</summary>
    public double Unit() => (Next() >> 11) / (double)(1UL << 53);

    public double DoubleIn(double lower, double upper) =>
        lower + Unit() * (upper - lower);
}
