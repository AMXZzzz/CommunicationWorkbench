using System.IO;
using System.Text.Json;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;
using Microsoft.CodeAnalysis.FindSymbols;
using Microsoft.CodeAnalysis.Rename;
using Microsoft.CodeAnalysis.Text;
using Workbench.SDK;
using Project = Microsoft.CodeAnalysis.Project;

namespace Workbench.Host;

// Runs only in the editor process. Each request uses the same unsaved documents as completion.
internal static class Navigation
{
    private sealed record Hit(string key, int start, int length, int line, string text, string role);
    private static Hit LocationOf(string key, SourceText source, TextSpan span, string role)
    {
        var line = source.Lines.GetLineFromPosition(span.Start);
        return new(key, span.Start, span.Length, line.LineNumber + 1, line.ToString().Trim(), role);
    }

    internal static async Task<object> Resolve(Document document, JsonElement input)
    {
        var action = input.Text("action");
        var position = input.GetProperty("position").GetInt32();
        var root = (await document.GetSyntaxRootAsync())!;
        var token = root.FindToken(position);
        if (position > 0 && !token.IsKind(SyntaxKind.IdentifierToken) && !token.IsKind(SyntaxKind.StringLiteralToken))
        {
            var previous = root.FindToken(position-1);
            if (previous.Span.End == position && previous.IsKind(SyntaxKind.IdentifierToken)) token = previous;
        }
        var model = (await document.GetSemanticModelAsync())!;
        if (action == "events" || action != "rename" && token.Parent is LiteralExpressionSyntax)
        {
            var call = token.Parent?.AncestorsAndSelf().OfType<InvocationExpressionSyntax>()
                .Select(i => EventCall(model, i)).FirstOrDefault(c => c != null);
            if (call == null) throw new InvalidOperationException("请在 Events.Publish 或 Events.Subscribe 的事件名上查找。");
            if (!input.TryGetProperty("groups",out _)) return new {kind="events"};
            return await Events(document.Project, input, call.Value.topic);
        }
        if (position < token.Span.Start || position > token.Span.End)
            throw new InvalidOperationException("请将光标放在符号上。");
        var symbol = await SymbolFinder.FindSymbolAtPositionAsync(document, token.SpanStart)
            ?? throw new InvalidOperationException("找不到符号，请检查名称及当前工程的语法。");
        if (symbol is IAliasSymbol alias && action is "definition" or "peek") symbol = alias.Target;
        if (symbol is IMethodSymbol method) symbol = method.ReducedFrom ?? method;
        symbol = symbol.OriginalDefinition;
        var project = document.Project;
        var keys = input.GetProperty("sources").EnumerateArray().ToDictionary(e=>e.Text("path"), e=>e.Text("key"));
        var hits = new List<Hit>();
        foreach (var location in symbol.Locations.Where(l=>l.IsInSource))
        {
            var doc = project.GetDocument(location.SourceTree);
            if (doc == null) continue;
            var source = await doc.GetTextAsync();
            var key = keys[doc.Name];
            if (key.Length == 0) // generated catalog, never an editable file
            {
                if (action == "references") continue;
                if (action == "rename") throw new InvalidOperationException("生成的绑定不能在代码中重命名，请在配置页修改。");
                if (action == "definition" && symbol is IPropertySymbol property)
                {
                    var owner = property.ContainingType.Name;
                    if (owner == "Devices" || owner.StartsWith("Route",StringComparison.Ordinal))
                        return new {kind="binding", owner, name=property.Name};
                }
                return Preview(doc.Name,source,location.SourceSpan);
            }
            hits.Add(LocationOf(key,source,location.SourceSpan,"定义"));
        }
        if (action == "references")
        {
            var groups = await SymbolFinder.FindReferencesAsync(symbol, project.Solution);
            foreach (var reference in groups.SelectMany(g=>g.Locations).Where(r=>!r.IsImplicit))
            {
                var doc = reference.Document;
                var key = keys[doc.Name];
                if (key.Length > 0) hits.Add(LocationOf(key,await doc.GetTextAsync(),reference.Location.SourceSpan,"引用"));
            }
            return new {kind="list",title=symbol.Name+" · 定义和引用",items=hits.Distinct().OrderBy(h=>h.key).ThenBy(h=>h.start)};
        }
        if (action == "rename")
        {
            if (hits.Count == 0 || symbol.IsImplicitlyDeclared || !token.IsKind(SyntaxKind.IdentifierToken))
                throw new InvalidOperationException("仅能重命名当前工程源码中的符号。");
            return await Rename(project,keys,symbol,input.Text("replacement"));
        }
        if (hits.Count == 1) return new {kind="source",target=hits[0]};
        if (hits.Count > 1) return new {kind="list",title=symbol.Name+" · 多处定义",items=hits};
        if (symbol.ContainingAssembly?.Name == typeof(Extension).Assembly.GetName().Name &&
            symbol.GetDocumentationCommentId() is string id && SdkSources.Value.TryGetValue(id,out var match))
            return Preview(match.tree.FilePath,match.tree.GetText(),match.span);
        var signature = symbol.ToDisplayString(SymbolDisplayFormat.CSharpErrorMessageFormat);
        return new {kind="preview",title="程序集 · "+symbol.ContainingAssembly?.Name,source=signature,start=0,length=signature.Length};
    }

    private static object Preview(string title, SourceText source, TextSpan span) =>
        new {kind="preview", title, source=source.ToString(), start=span.Start, length=span.Length};

    // Index the SDK shipped with this exact host by Roslyn documentation ID, including overloads.
    private static readonly Lazy<Dictionary<string,(SyntaxTree tree,TextSpan span)>> SdkSources = new(() =>
    {
        var assembly = typeof(Navigation).Assembly;
        var trees = assembly.GetManifestResourceNames().Where(n=>n.StartsWith("SDK.") && n.EndsWith(".cs"))
            .Select(n=>{
                using var reader = new StreamReader(assembly.GetManifestResourceStream(n)!);
                return CSharpSyntaxTree.ParseText(reader.ReadToEnd().ReplaceLineEndings("\n"),path:n[4..]);
            }).ToArray();
        var globals=CSharpSyntaxTree.ParseText("global using System; global using System.Collections.Generic; global using System.Linq; global using System.Threading; global using System.Threading.Tasks;");
        var compilation = CSharpCompilation.Create("SdkSource", trees.Append(globals),
            ((string)AppContext.GetData("TRUSTED_PLATFORM_ASSEMBLIES")!).Split(Path.PathSeparator)
            .Where(p=>!p.StartsWith(AppContext.BaseDirectory,StringComparison.OrdinalIgnoreCase))
            .Select(p=>MetadataReference.CreateFromFile(p)));
        var index = new Dictionary<string,(SyntaxTree,TextSpan)>();
        foreach (var tree in trees)
        {
            var model=compilation.GetSemanticModel(tree);
            foreach(var node in tree.GetRoot().DescendantNodes().Where(n=>n is MemberDeclarationSyntax or VariableDeclaratorSyntax))
                if (model.GetDeclaredSymbol(node) is {} s && s.GetDocumentationCommentId() is string id && s.Locations.FirstOrDefault() is {} loc)
                    index[id]=(tree,loc.SourceSpan);
        }
        return index;
    });

    private static (string topic,string role,TextSpan span)? EventCall(SemanticModel model, InvocationExpressionSyntax call)
    {
        if (model.GetSymbolInfo(call).Symbol is not IMethodSymbol method ||
            method.Name is not ("Publish" or "Subscribe") || method.ContainingType.ToDisplayString()!="Workbench.SDK.Events"
            || method.ContainingAssembly.Name!=typeof(Extension).Assembly.GetName().Name) return null;
        var arg=call.ArgumentList.Arguments.FirstOrDefault(a=>a.NameColon?.Name.Identifier.ValueText=="topic")
            ?? call.ArgumentList.Arguments.FirstOrDefault();
        if (arg==null || model.GetConstantValue(arg.Expression) is not { HasValue:true, Value:string topic }) return null;
        return (topic,method.Name=="Publish" ? "发布":"订阅",arg.Expression.Span);
    }

    private static async Task<object> Events(Project project, JsonElement input, string topic)
    {
        var hits = new List<Hit>();
        var generatedPath=input.GetProperty("sources").EnumerateArray().Single(row=>row.Text("key").Length==0).Text("path");
        var generated=project.Documents.Single(d=>d.Name==generatedPath);
        var template=project;
        foreach(var id in project.DocumentIds.Where(id=>id!=generated.Id)) template=template.RemoveDocument(id);
        foreach (var group in input.GetProperty("groups").EnumerateArray())
        {
            // Separate compilations keep identical namespaces or classes in different extensions independent.
            var current=template;
            var keys=new Dictionary<string,string>();
            foreach (var row in group.EnumerateArray())
            {
                var path=row.Text("path");
                keys[path]=row.Text("key");
                current=current.AddDocument(path,row.Text("source")).Project;
            }
            foreach (var doc in current.Documents.Where(d=>d.Id!=generated.Id))
            {
                var tree=(await doc.GetSyntaxRootAsync())!;
                var model=(await doc.GetSemanticModelAsync())!;
                foreach (var call in tree.DescendantNodes().OfType<InvocationExpressionSyntax>())
                    if (EventCall(model,call) is {} item && item.topic==topic)
                        hits.Add(LocationOf(keys[doc.Name],await doc.GetTextAsync(),item.span,item.role));
            }
        }
        return new {kind="list",title="事件 · "+topic+" · 发布和订阅",items=hits};
    }

    private static async Task<object> Rename(Project project, Dictionary<string,string> keys, ISymbol symbol, string name)
    {
        if (!SyntaxFacts.IsValidIdentifier(name) || SyntaxFacts.GetKeywordKind(name)!=SyntaxKind.None || name==symbol.Name)
            throw new InvalidOperationException("请输入不同的新名称，使用有效的 C# 标识符。");
        var solution=await Renamer.RenameSymbolAsync(project.Solution,symbol,new SymbolRenameOptions(),name);
        var updated=solution.GetProject(project.Id)!;
        var changes=new List<object>();
        foreach (var id in updated.GetChanges(project).GetChangedDocuments())
        {
            var doc=updated.GetDocument(id)!;
            var key=keys[doc.Name];
            if (key.Length==0 || (await doc.GetSyntaxRootAsync())!.GetAnnotatedNodesAndTokens("Conflict").Any())
                throw new InvalidOperationException("重命名与现有符号或生成的绑定冲突。");
            changes.Add(new {key,source=(await doc.GetTextAsync()).ToString()});
        }
        if(changes.Count==0)throw new InvalidOperationException("没有可重命名的位置。");
        static async Task<IEnumerable<string>> Errors(Project p) =>
            (await p.GetCompilationAsync())!.GetDiagnostics().Where(d=>d.Severity==DiagnosticSeverity.Error).Select(d=>d.Id+" "+d.GetMessage());
        var error=(await Errors(updated)).Except(await Errors(project)).FirstOrDefault();
        if(error!=null)throw new InvalidOperationException("重命名会产生编译错误 · "+error);
        return new {kind="rename",changes};
    }
}
