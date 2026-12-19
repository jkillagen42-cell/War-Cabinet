using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace WarCabinet.Core;

/// <summary>
/// Writes timestamps in the same whole-second ISO-8601 form the Swift app uses
/// ("2024-01-01T10:00:00Z"). The default System.Text.Json DateTimeOffset writer
/// includes fractional seconds, which Swift's `.iso8601` decoder rejects.
/// </summary>
internal sealed class InterchangeDateJsonConverter : JsonConverter<DateTimeOffset>
{
    private const string Format = "yyyy-MM-dd'T'HH:mm:ss'Z'";

    public override DateTimeOffset Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType == JsonTokenType.String)
        {
            var text = reader.GetString();
            if (text is not null
                && DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.None, out var value))
            {
                return value;
            }
        }
        throw new JsonException("The campaign file contains an invalid date.");
    }

    public override void Write(Utf8JsonWriter writer, DateTimeOffset value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.ToUniversalTime().ToString(Format, CultureInfo.InvariantCulture));
}
