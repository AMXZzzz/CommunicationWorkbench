using System.Collections.Immutable;
using System.IO;
using System.Reflection;
using System.Text.Json;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.Completion;
using Microsoft.CodeAnalysis.Host.Mef;
using Microsoft.CodeAnalysis.Text;
using Workbench.SDK;

namespace Workbench.Host;

internal static class Compiler
{
    private static readonly CSharpParseOptions Syntax = new(LanguageVersion.CSharp14);
    private static readonly CSharpCompilationOptions Options = new(OutputKind.DynamicallyLinkedLibrary,
        nullableContextOptions: NullableContextOptions.Enable, optimizationLevel: OptimizationLevel.Release);
    private static readonly ImmutableArray<MetadataReference> References = ((string)AppContext.GetData("TRUSTED_PLATFORM_ASSEMBLIES")!)
        .Split(Path.PathSeparator)
        .Where(path => !path.StartsWith(AppContext.BaseDirectory, StringComparison.OrdinalIgnoreCase))
        .Append(typeof(Extension).Assembly.Location)
        .Distinct(StringComparer.OrdinalIgnoreCase)
        .Select(path => MetadataReference.CreateFromFile(path)).ToImmutableArray<MetadataReference>();

    internal static Type Build(JsonElement input)
    {
        var trees = input.GetProperty("sources").EnumerateArray().Select(s =>
            CSharpSyntaxTree.ParseText(s.Text("source"), Syntax, s.Text("path"), System.Text.Encoding.UTF8));
        var compilation = CSharpCompilation.Create(input.Text("id"), trees, References, Options);
        using var code = new MemoryStream();
        using var pdb = new MemoryStream();
        var result = compilation.Emit(code,pdb);
        foreach (var d in result.Diagnostics.Where(d => d.Severity >= DiagnosticSeverity.Warning).Take(40))
            Program.Send(new {op="log", level=d.Severity==DiagnosticSeverity.Error?"ERR":"WRN", message=d.ToString()});
        if (!result.Success) throw new InvalidOperationException("编译失败，请检查输出中的文件和行号");
        var types = Assembly.Load(code.ToArray(),pdb.ToArray()).GetTypes();
        var entries = types.Where(t => !t.IsAbstract && typeof(Extension).IsAssignableFrom(t)).ToArray();
        if (entries.Length==1) return entries[0];
        if (entries.Length==0 && types.FirstOrDefault(t=>t.Name==input.Text("id") &&
            t.GetMethod("OnStart",Type.EmptyTypes)!=null) is {} legacy) return legacy;
        throw new InvalidOperationException("每个工程需要一个继承 Workbench.SDK.Extension 的非抽象入口类");
    }

    internal static async Task Complete()
    {
        var assemblies = MefHostServices.DefaultAssemblies.Add(Assembly.Load("Microsoft.CodeAnalysis.CSharp.Features"));
        using var workspace = new AdhocWorkspace(MefHostServices.Create(assemblies.Distinct()));
        var project = workspace.AddProject("Editor", LanguageNames.CSharp)
            .WithCompilationOptions(Options).WithParseOptions(Syntax).WithMetadataReferences(References);
        var files = new Dictionary<string,DocumentId>();
        while (Console.ReadLine() is {} line)
        {
            using var json = JsonDocument.Parse(line);
            var input=json.RootElement;
            var ticket=input.GetProperty("ticket").GetInt32();
            var navigation=input.TryGetProperty("action",out _);
            try
            {
                var keep=new HashSet<string>();
                foreach (var row in input.GetProperty("sources").EnumerateArray())
                {
                    var name=row.Text("path");
                    keep.Add(name);
                    var source=SourceText.From(row.Text("source"));
                    if (files.TryGetValue(name,out var id))
                    {
                        var doc=project.GetDocument(id)!;
                        if (!source.ContentEquals(await doc.GetTextAsync())) project=doc.WithText(source).Project;
                    }
                    else
                    {
                        var added=project.AddDocument(name,source);
                        files[name]=added.Id;
                        project=added.Project;
                    }
                }
                foreach (var old in files.Keys.Except(keep).ToArray())
                {
                    project=project.RemoveDocument(files[old]);
                    files.Remove(old);
                }
                var document=project.GetDocument(files[input.Text("file")])!;
                if (navigation)
                {
                    var result = await Navigation.Resolve(document,input);
                    Program.Send(new {op="navigation",ticket,result});
                    continue;
                }
                var service=CompletionService.GetService(document)!;
                var list=await service.GetCompletionsAsync(document,input.GetProperty("position").GetInt32());
                var prefix=input.Text("prefix");
                var matches=list.ItemsList.Where(item=>item.FilterText.StartsWith(prefix,StringComparison.OrdinalIgnoreCase))
                    .OrderByDescending(item=>item.FilterText.Equals(prefix,StringComparison.OrdinalIgnoreCase))
                    .ThenByDescending(item=>item.Rules.MatchPriority).Take(80);
                var items=new List<object>();
                foreach(var item in matches)
                {
                    var change=await service.GetChangeAsync(document,item);
                    if (change.TextChange.Span!=list.Span || string.IsNullOrEmpty(change.TextChange.NewText)) continue;
                    items.Add(new {name=change.TextChange.NewText, info=item.Tags.FirstOrDefault()??"C#"});
                }
                Program.Send(new {op="completion",ticket,items});
            }
            catch (Exception e) { Program.Send(new {op=navigation?"navigation":"completion",ticket,error=e.Message,items=Array.Empty<object>()}); }
        }
    }
}
