using System.DirectoryServices.Protocols;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Microsoft.Graph;
using Microsoft.Graph.Models;
using Microsoft.Graph.Users.Item.AssignLicense;
using Microsoft.Kiota.Abstractions;
using Microsoft.Kiota.Serialization.Json;

const string GraphUrl = "https://graph.microsoft.com/v1.0";
var counts = Enum.GetNames<Kind>().ToDictionary(name => name, _ => 0);
int index = 0;
try
{
    using var input = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(true, true), false);
    using var doc = JsonDocument.Parse(input.ReadToEnd());
    var root = doc.RootElement;
    Require(root.ValueKind == JsonValueKind.Object &&
            root.EnumerateObject().Count(p => p.NameEquals("actions")) == 1 &&
            root.GetProperty("actions").ValueKind == JsonValueKind.Array, "expected one actions array");

    var graph = new BaseGraphServiceClient(DispatchProxy.Create<IRequestAdapter, OfflineAdapter>());
    foreach (var action in root.GetProperty("actions").EnumerateArray())
    {
        ++index;
        Require(action.ValueKind == JsonValueKind.Object && action.EnumerateObject().Count() == 3,
            "expected exactly kind, user and target");
        var name = Field(action, "kind");
        var user = Field(action, "user");
        var target = Field(action, "target");
        Require(counts.ContainsKey(name), "unknown kind");
        var kind = Enum.Parse<Kind>(name);
        if (kind is Kind.AdCreate or Kind.AdDisable or Kind.AdGroupAdd or Kind.AdGroupRemove)
            VerifyAd(kind, user, target);
        else
            VerifyCloud(graph, kind, Id(user), Id(target));
        counts[name]++;
    }

    var missing = counts.Where(pair => pair.Value == 0).Select(pair => pair.Key).ToArray();
    if (missing.Length > 0)
    {
        Console.Error.WriteLine("Missing kinds: " + string.Join(", ", missing));
        return 1;
    }
    Console.WriteLine($"Verified {index} actions: " + string.Join(", ", counts.Select(p => $"{p.Key}={p.Value}")));
    return 0;
}
catch (Exception ex)
{
    var message = ex switch
    {
        InvalidDataException => ex.Message,
        JsonException or DecoderFallbackException => "invalid UTF-8 JSON",
        _ => $"verification failed ({ex.GetType().Name})"
    };
    Console.Error.WriteLine(index > 0 ? $"Action {index}: {message}" : message);
    return 1;
}

static void Require(bool valid, string message)
{
    if (!valid) throw new InvalidDataException(message);
}

static string Field(JsonElement action, string name)
{
    Require(action.TryGetProperty(name, out var field) && field.ValueKind == JsonValueKind.String,
        $"expected string {name}");
    return field.GetString()!;
}

static Guid Id(string value)
{
    Require(Guid.TryParseExact(value, "D", out var id) && id != Guid.Empty &&
            value.Equals(id.ToString(), StringComparison.OrdinalIgnoreCase), "expected nonzero GUID");
    return id;
}

static string CommonName(string dn, string ou)
{
    var match = Regex.Match(dn, @"\ACN=([A-Za-z0-9][A-Za-z0-9 ._()'-]*),OU=" + ou + @",DC=venue,DC=example\z");
    Require(match.Success && !match.Groups[1].Value.EndsWith(' '), $"invalid {ou} DN");
    return match.Groups[1].Value;
}

static void VerifyAd(Kind kind, string user, string target)
{
    var cn = CommonName(user, "Staff");
    if (kind == Kind.AdCreate)
    {
        Require(Regex.IsMatch(target, @"\A[A-Za-z0-9_'-]+(?:\.[A-Za-z0-9_'-]+)*@venue\.example\z"), "invalid fixture UPN");
        // A disabled directory record only. No sign-in activation.
        var add = new AddRequest(user,
            new DirectoryAttribute("objectClass", "top", "person", "organizationalPerson", "user"),
            new DirectoryAttribute("cn", cn),
            new DirectoryAttribute("userPrincipalName", target),
            new DirectoryAttribute("userAccountControl", "514"));
        Require(add.DistinguishedName == user && add.Attributes.Count == 4, "invalid add request");
        CheckAttribute(add.Attributes[0], "objectClass", "top", "person", "organizationalPerson", "user");
        CheckAttribute(add.Attributes[1], "cn", cn);
        CheckAttribute(add.Attributes[2], "userPrincipalName", target);
        CheckAttribute(add.Attributes[3], "userAccountControl", "514");
        return;
    }

    ModifyRequest modify;
    if (kind == Kind.AdDisable)
    {
        Require(target == "", "AdDisable requires empty target");
        modify = new ModifyRequest(user, DirectoryAttributeOperation.Replace, "userAccountControl", "514");
    }
    else
    {
        CommonName(target, "Groups");
        var op = kind == Kind.AdGroupAdd ? DirectoryAttributeOperation.Add : DirectoryAttributeOperation.Delete;
        modify = new ModifyRequest(target, op, "member", user);
    }

    Require(modify.Modifications.Count == 1, "expected one modification");
    var change = modify.Modifications[0];
    if (kind == Kind.AdDisable)
    {
        Require(modify.DistinguishedName == user && change.Operation == DirectoryAttributeOperation.Replace,
            "invalid disable request");
        CheckAttribute(change, "userAccountControl", "514");
    }
    else
    {
        Require(modify.DistinguishedName == target && change.Operation ==
            (kind == Kind.AdGroupRemove ? DirectoryAttributeOperation.Delete : DirectoryAttributeOperation.Add),
            "invalid membership request");
        CheckAttribute(change, "member", user);
    }
}

static void CheckAttribute(DirectoryAttribute attribute, string name, params string[] values) =>
    Require(attribute.Name == name && attribute.GetValues(typeof(string)).SequenceEqual(values), $"invalid {name}");

static void VerifyCloud(BaseGraphServiceClient graph, Kind kind, Guid user, Guid target)
{
    if (kind == Kind.CloudGroupRemove)
    {
        var request = graph.Groups[target.ToString()].Members[user.ToString()].Ref.ToDeleteRequestInformation();
        CheckGraph(request, Method.DELETE, $"/groups/{target}/members/{user}/$ref", null);
    }
    else if (kind == Kind.CloudGroupAdd)
    {
        var body = new ReferenceCreate { OdataId = $"{GraphUrl}/directoryObjects/{user}" };
        var request = graph.Groups[target.ToString()].Members.Ref.ToPostRequestInformation(body);
        CheckGraph(request, Method.POST, $"/groups/{target}/members/$ref",
            new JsonObject { ["@odata.id"] = $"{GraphUrl}/directoryObjects/{user}" });
    }
    else
    {
        bool add = kind == Kind.LicenseAdd;
        var body = new AssignLicensePostRequestBody
        {
            AddLicenses = add ? [new AssignedLicense { SkuId = target }] : [],
            RemoveLicenses = add ? [] : [target]
        };
        var request = graph.Users[user.ToString()].AssignLicense.ToPostRequestInformation(body);
        CheckGraph(request, Method.POST, $"/users/{user}/assignLicense", JsonSerializer.SerializeToNode(new
        {
            addLicenses = add ? new[] { new { skuId = target } } : [],
            removeLicenses = add ? Array.Empty<Guid>() : [target]
        }));
    }
}

static void CheckGraph(RequestInformation request, Method verb, string path, JsonNode? expected)
{
    Require(request.HttpMethod == verb && request.URI.AbsoluteUri == GraphUrl + path, "invalid Graph method or URL");
    using var content = request.Content;
    if (expected is null)
        Require(content is null || content.ReadByte() == -1, "unexpected Graph body");
    else
        Require(content != null && JsonNode.DeepEquals(JsonNode.Parse(content), expected), "invalid Graph body");
}

enum Kind { AdCreate, AdGroupAdd, AdGroupRemove, AdDisable, CloudGroupAdd, CloudGroupRemove, LicenseAdd, LicenseRemove }

// Kiota can expand URLs and serialize JSON here, but has no transport.
public class OfflineAdapter : DispatchProxy
{
    protected override object? Invoke(MethodInfo? method, object?[]? args) => method?.Name switch
    {
        "EnableBackingStore" => null, // No change tracking for one-shot serialization.
        "get_BaseUrl" => "https://graph.microsoft.com/v1.0",
        "get_SerializationWriterFactory" => new JsonSerializationWriterFactory(),
        _ => throw new NotSupportedException()
    };
}
