using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;
using Microsoft.CodeAnalysis.Operations;

// One request per solution. The editor supplies text, including unsaved buffers.
// Never load an extension assembly, run MSBuild or execute project analyzers.
Console.InputEncoding = Console.OutputEncoding = new UTF8Encoding(false);
var json = new JsonSerializerOptions(JsonSerializerDefaults.Web);
while (Console.ReadLine() is { } line)
{
    try
    {
        var files = JsonSerializer.Deserialize<Dictionary<string, string>>(line, json)!;
        Console.WriteLine(JsonSerializer.Serialize(Indexer.Analyze(files), json));
    }
    catch (Exception e)
    {
        Console.WriteLine(JsonSerializer.Serialize(new { error = e.Message }, json));
    }
}

record LocationInfo(string File, int Line, int Column, int Length)
{
    internal static LocationInfo From(Location location)
    {
        var pos = location.GetLineSpan().StartLinePosition;
        return new(location.SourceTree!.FilePath, pos.Line, pos.Character, location.SourceSpan.Length);
    }
}
record Definition(string Name, string Type, string Note, LocationInfo Declaration);
record Site(string Name, string Type, string Role, string Method, LocationInfo Call, int EndLine, LocationInfo Target);

static class Indexer
{
    static readonly CSharpParseOptions Options = new(LanguageVersion.Latest,
        preprocessorSymbols: ["TRACE", "NET", "NET10_0", "NET10_0_OR_GREATER", "WINDOWS"]);
    static readonly MetadataReference[] References = ((string)AppContext.GetData("TRUSTED_PLATFORM_ASSEMBLIES")!)
        .Split(Path.PathSeparator)
        .Where(file => Path.GetFileName(file) is "System.Private.CoreLib.dll" or "System.Runtime.dll"
            or "System.Collections.dll" or "System.Linq.dll" or "System.Threading.dll" or "System.Threading.Tasks.dll"
            or "System.Console.dll" or "Workbench.SDK.dll")
        .Select(file => MetadataReference.CreateFromFile(file)).ToArray();

    public static object Analyze(Dictionary<string,string> files)
    {
        var trees = files.Select(pair => CSharpSyntaxTree.ParseText(pair.Value, Options, pair.Key)).ToArray();
        var code = CSharpCompilation.Create("Workspace", trees, References,
            new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary));
        var definitions = new List<Definition>();
        var sites = new List<Site>();
        foreach (var tree in trees)
        {
            var root = tree.GetRoot();
            var model = code.GetSemanticModel(tree);
            if (tree.FilePath == "Workbench.g.cs") continue;
            if (tree.FilePath == "Shared/Topics.cs")
            {
                foreach (var symbol in root.DescendantNodes()
                    .Where(node => node is VariableDeclaratorSyntax or PropertyDeclarationSyntax)
                    .Select(node => model.GetDeclaredSymbol(node)))
                {
                    if (symbol is not { IsStatic: true, ContainingType.Name: "Topics" }) continue;
                    var type = symbol switch
                    {
                        IFieldSymbol { IsReadOnly: true } field => field.Type,
                        IPropertySymbol { SetMethod: null } property => property.Type,
                        _ => null
                    };
                    if (type is not INamedTypeSymbol { Name: "Topic", Arity: 1, ContainingAssembly.Name: "Workbench.SDK" } topic)
                        continue;
                    var name = TopicName(Initializer(symbol, code), code);
                    if (string.IsNullOrWhiteSpace(name)) continue;
                    var xml = symbol.GetDocumentationCommentXml();
                    var note = string.IsNullOrEmpty(xml) ? "" : XElement.Parse(xml).Element("summary")?.Value.Trim() ?? "";
                    definitions.Add(new(name, TypeName(topic.TypeArguments[0]), note, LocationInfo.From(symbol.Locations[0])));
                }
                continue;
            }
            foreach (var call in root.DescendantNodes().OfType<InvocationExpressionSyntax>())
            {
                var name = call.Expression switch
                {
                    MemberAccessExpressionSyntax member => member.Name,
                    SimpleNameSyntax simple => simple,
                    _ => null
                };
                if (name?.Identifier.ValueText is not ("Subscribe" or "Publish")) continue;
                if (model.GetOperation(call) is not IInvocationOperation invocation) continue;
                var method = invocation.TargetMethod;
                if (method.ContainingAssembly?.Name != "Workbench.SDK") continue;
                var type = method.ContainingType;
                string? topicName;
                ITypeSymbol valueType;
                if (type is { Name: "Topic", Arity: 1 })
                {
                    topicName = TopicName(invocation.Instance, code);
                    valueType = type.TypeArguments[0];
                }
                else if (type.Name == "Events" && method.Arity == 1)
                {
                    topicName = Constant(Argument(invocation, "topic"));
                    valueType = method.TypeArguments[0];
                }
                else continue;
                if (string.IsNullOrWhiteSpace(topicName)) continue;

                var publish = method.Name == "Publish";
                var owner = model.GetEnclosingSymbol(call.SpanStart);
                while (owner is IMethodSymbol { MethodKind: MethodKind.AnonymousFunction })
                    owner = owner.ContainingSymbol;
                var location = LocationInfo.From(name.Identifier.GetLocation());
                var target = location;
                if (!publish)
                {
                    var handler = Unwrap(Argument(invocation, "handler"));
                    if (handler is IMethodReferenceOperation reference &&
                        reference.Method.Locations.FirstOrDefault(l => l.IsInSource) is { } declaration)
                    {
                        owner = reference.Method;
                        target = LocationInfo.From(declaration);
                    }
                    else if (handler is IAnonymousFunctionOperation lambda)
                        target = LocationInfo.From(lambda.Syntax.GetFirstToken().GetLocation());
                }
                var label = owner?.ContainingType is { } parent ? $"{parent.Name}.{owner.Name}" : owner?.Name ?? "";
                sites.Add(new(topicName, TypeName(valueType), publish ? "publish" : "subscribe",
                    label, location, call.GetLocation().GetLineSpan().EndLinePosition.Line, target));
            }
        }
        return new { definitions, sites };
    }

    static string TypeName(ITypeSymbol type) => type.ToDisplayString(SymbolDisplayFormat.MinimallyQualifiedFormat);

    static IOperation? Argument(IInvocationOperation call, string name) =>
        call.Arguments.FirstOrDefault(a => a.Parameter?.Name == name)?.Value;

    static IOperation? Unwrap(IOperation? value) => value switch
    {
        IConversionOperation conversion => Unwrap(conversion.Operand),
        IDelegateCreationOperation creation => Unwrap(creation.Target),
        _ => value
    };

    static string? Constant(IOperation? value) =>
        value?.ConstantValue is { HasValue: true, Value: string text } ? text : null;

    static IOperation? Initializer(ISymbol symbol, Compilation code)
    {
        var initial = symbol.DeclaringSyntaxReferences.FirstOrDefault()?.GetSyntax() switch
        {
            VariableDeclaratorSyntax variable => variable.Initializer?.Value,
            PropertyDeclarationSyntax prop => prop.Initializer?.Value ?? prop.ExpressionBody?.Expression,
            _ => null
        };
        return initial == null ? null : code.GetSemanticModel(initial.SyntaxTree).GetOperation(initial);
    }

    // Resolve the actual wire name, including nameof, constants and local aliases.
    static string? TopicName(IOperation? receiver, Compilation code)
    {
        var seen = new HashSet<ISymbol>(SymbolEqualityComparer.Default);
        while (true)
        {
            receiver = Unwrap(receiver);
            if (receiver is IObjectCreationOperation { Arguments.Length: 1 } constructor)
                return Constant(constructor.Arguments[0].Value);
            ISymbol? alias = receiver switch
            {
                ILocalReferenceOperation local => local.Local,
                IFieldReferenceOperation { Field.IsReadOnly: true } field => field.Field,
                IPropertyReferenceOperation { Property.SetMethod: null } property => property.Property,
                _ => null
            };
            if (alias == null || !seen.Add(alias)) return null;
            receiver = Initializer(alias, code);
        }
    }
}
