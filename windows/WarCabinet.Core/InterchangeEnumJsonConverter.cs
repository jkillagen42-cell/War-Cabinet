using System.Text.Json;
using System.Text.Json.Serialization;

namespace WarCabinet.Core;

/// <summary>Serializes campaign enums using the Swift models' raw wire values.</summary>
internal sealed class InterchangeEnumJsonConverterFactory : JsonConverterFactory
{
    private static readonly HashSet<Type> SupportedTypes =
    [
        typeof(Doctrine), typeof(Terrain), typeof(ResourceType), typeof(Provenance),
        typeof(IntelSource), typeof(DiplomaticRelation), typeof(MarketDirection),
        typeof(Department), typeof(OrderStatus), typeof(OrderOutcome),
    ];

    public override bool CanConvert(Type typeToConvert) => SupportedTypes.Contains(typeToConvert);

    public override JsonConverter CreateConverter(Type typeToConvert, JsonSerializerOptions options) =>
        (JsonConverter)Activator.CreateInstance(typeof(InterchangeEnumJsonConverter<>).MakeGenericType(typeToConvert))!;
}

internal sealed class InterchangeEnumJsonConverter<TEnum> : JsonConverter<TEnum>
    where TEnum : struct, Enum
{
    private static readonly Dictionary<string, TEnum> Values = BuildValues();

    public InterchangeEnumJsonConverter()
    {
    }

    public override TEnum Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        Parse(reader.GetString());

    public override void Write(Utf8JsonWriter writer, TEnum value, JsonSerializerOptions options) =>
        writer.WriteStringValue(ToWire(value));

    public override TEnum ReadAsPropertyName(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        Parse(reader.GetString());

    public override void WriteAsPropertyName(Utf8JsonWriter writer, TEnum value, JsonSerializerOptions options) =>
        writer.WritePropertyName(ToWire(value));

    private static TEnum Parse(string? text)
    {
        if (text is not null && Values.TryGetValue(text, out var value)) return value;
        throw new JsonException($"Unknown {typeof(TEnum).Name} value '{text}'.");
    }

    private static Dictionary<string, TEnum> BuildValues()
    {
        var values = new Dictionary<string, TEnum>(StringComparer.OrdinalIgnoreCase);
        foreach (var value in Enum.GetValues<TEnum>())
        {
            var name = value.ToString();
            values[name] = value;
            values[JsonNamingPolicy.CamelCase.ConvertName(name)] = value;
            values[ToWire(value)] = value;
        }
        return values;
    }

    private static string ToWire(TEnum value) => (object)value switch
    {
        Doctrine doctrine => doctrine.ToWire(),
        Terrain terrain => terrain.ToWire(),
        ResourceType resource => resource.ToWire(),
        Provenance provenance => provenance.ToString().ToLowerInvariant(),
        IntelSource source => source switch
        {
            IntelSource.DirectObservation => "Direct Observation",
            IntelSource.EspionageReport => "Espionage Report",
            IntelSource.SharedIntelligence => "Shared Intelligence",
            IntelSource.Inference => "Inference",
            _ => source.ToString(),
        },
        DiplomaticRelation relation => relation.ToWire(),
        MarketDirection direction => direction.ToWire(),
        Department department => department.ToWire(),
        OrderStatus status => status.Label(),
        OrderOutcome outcome => outcome.Label(),
        _ => JsonNamingPolicy.CamelCase.ConvertName(value.ToString()),
    };
}
