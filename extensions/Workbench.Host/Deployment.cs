using System.IO;
using System.Reflection;
using System.Runtime.Loader;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Workbench.SDK;

namespace Workbench.Host;

// One worker per deployment. Resolve package assemblies beside the generated DLL,
// sharing the SDK identity and session with the host.
internal sealed partial class Deployment(string assembly) : AssemblyLoadContext
{
    private readonly AssemblyDependencyResolver resolver = new(assembly);
    protected override Assembly? Load(AssemblyName name)
    {
        var sdk = typeof(Extension).Assembly;
        var identity = sdk.GetName();
        if (name.Name == identity.Name)
        {
            if (name.Version != identity.Version)
                throw new FileLoadException($"扩展引用的 SDK {name.Version} 与当前 SDK {identity.Version} 不一致，请在 VS 重新生成工程");
            return sdk;
        }
        var path = resolver.ResolveAssemblyToPath(name);
        return path == null ? null : LoadFromAssemblyPath(path);
    }
    protected override IntPtr LoadUnmanagedDll(string name) =>
        resolver.ResolveUnmanagedDllToPath(name) is { } path ? LoadUnmanagedDllFromPath(path) : IntPtr.Zero;

    private static string Digest(string root)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        foreach (var file in Directory.EnumerateFiles(root,"*",SearchOption.AllDirectories).Order(StringComparer.Ordinal))
        {
            hash.AppendData(Encoding.UTF8.GetBytes(Path.GetRelativePath(root,file)+"\0"));
            using var stream = File.OpenRead(file);
            hash.AppendData(SHA256.HashData(stream));
        }
        return Convert.ToHexString(hash.GetHashAndReset());
    }

    internal static Type Load(JsonElement input) =>
        Load(input.Text("id"),input.Text("runtime"),input.Text("version"));

    private static Type Load(string id, string runtime, string version)
    {
        var root = Path.Combine(runtime,version);
        if (version.Length!=64 || !version.All(Uri.IsHexDigit) || Digest(root)!=version)
            throw new InvalidDataException("运行文件已变化，请工程师在 VS 重新生成");
        var dll = Path.Combine(root,id+".dll");
        var assembly = new Deployment(dll).LoadFromAssemblyPath(dll);
        var sdk = typeof(Extension).Assembly.GetName();
        var reference = assembly.GetReferencedAssemblies().FirstOrDefault(a=>a.Name==sdk.Name);
        if (reference!=null && reference.Version!=sdk.Version)
            throw new InvalidDataException($"工程引用 SDK {reference.Version}，当前为 {sdk.Version}，请在 VS 重新生成并授权");
        var types = assembly.GetTypes();
        var entries = types.Where(t => !t.IsAbstract && typeof(Extension).IsAssignableFrom(t)).ToArray();
        if (entries.Length!=1)
            throw new InvalidOperationException("每个工程需要一个继承 Workbench.SDK.Extension 的非抽象入口类");
        var entry=entries[0];
        if (entry.ContainsGenericParameters || entry.GetConstructor(Type.EmptyTypes)==null)
            throw new InvalidOperationException("扩展入口必须能通过公共无参构造函数实例化，请修改后在 VS 重新生成。");
        return entry;
    }

    private static string FileHash(string path)
    {
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream));
    }

    // Match the MSBuild input set, including additions and deletions. Changes to
    // descriptions in generated XML comments do not change device bindings.
    private static IEnumerable<string> Inputs(string project)
    {
        foreach (var path in Directory.EnumerateFileSystemEntries(project))
        {
            if (Path.GetFileName(path).ToLowerInvariant() is "bin" or "obj" or ".git" or ".vs" or ".vscode") continue;
            if (File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint))
                throw new InvalidDataException("工程目录中存在链接，无法核对生成记录。");
            if (!Directory.Exists(path)) yield return path;
            else foreach (var item in Directory.EnumerateFiles(path,"*",new EnumerationOptions {
                RecurseSubdirectories=true, AttributesToSkip=FileAttributes.ReparsePoint, IgnoreInaccessible=false
            })) yield return item;
        }
        foreach (var name in new[]{"Workbench.g.cs","Workbench.g.targets","Workbench.SDK.dll"})
            yield return Path.GetFullPath(Path.Combine(project,"..",name));
    }

    private static IEnumerable<string> Bindings(string file) =>
        File.ReadLines(file).Where(line => !line.TrimStart().StartsWith("//",StringComparison.Ordinal));

    private static void VerifySources(string project, string record, Dictionary<string,string> expected)
    {
        foreach (var file in Inputs(project))
        {
            if (file.EndsWith(".user",StringComparison.OrdinalIgnoreCase) ||
                file.EndsWith("_wpftmp.csproj",StringComparison.OrdinalIgnoreCase)) continue;
            var name = Path.GetRelativePath(project,file).Replace('\\','/');
            if (expected.Remove(name,out var hash))
            {
                if (FileHash(file)==hash) continue;
                var saved=record+".bindings";
                if (name=="../Workbench.g.cs" && File.Exists(saved) && FileHash(saved)==hash &&
                    Bindings(file).SequenceEqual(Bindings(saved))) continue;
            }
            throw new InvalidDataException($"{name} 已变化，请先在 VS 重新生成此工程。");
        }
        if (expected.Count!=0)
            throw new InvalidDataException("工程文件已删除，请先在 VS 重新生成此工程。");
    }

    private static string Inside(string root, string path)
    {
        var full=Path.GetFullPath(path,root);
        if (!full.StartsWith(Path.TrimEndingDirectorySeparator(root)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("生成路径超出工程目录，请检查输出设置。");
        return full;
    }

    // Only an engineer's explicit launch inspects the IDE output. Operator
    // launches and automatic recovery always use Load with the pinned version.
    internal static int Inspect(JsonElement input)
    {
        var id=input.Text("id");
        var root=input.Text("runtime");
        var project=Path.GetFullPath(Path.Combine(input.Text("source"),id));
        var record=Path.Combine(project,"obj","Workbench.lastbuild");
        if (!File.Exists(record))
            throw new InvalidDataException($"未找到 {id} 的成功生成记录，请先在 VS 生成该工程。");
        var lines=File.ReadAllLines(record);
        if (lines.Length<3) throw new InvalidDataException("生成记录不完整，请在 VS 重新生成。");
        var output=Inside(project,lines[0]);
        var sources=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        var products=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in lines.Skip(1))
        {
            var parts=line.Split('|',3);
            if (parts.Length!=3 || parts[0] is not ("S" or "B"))
                throw new InvalidDataException("生成记录无效，请在 VS 重新生成。");
            (parts[0]=="S" ? sources : products).Add(parts[2].Replace('\\','/'),parts[1]);
        }
        if (!products.ContainsKey(id+".dll"))
            throw new InvalidDataException($"缺少 {id}.dll，请检查程序集名称并在 VS 重新生成。");
        var staging=Directory.CreateDirectory(Path.Combine(root,Guid.NewGuid().ToString("N"))).FullName;
        try
        {
            foreach (var (name,hash) in products)
            {
                var file=Inside(output,name);
                var copy=Inside(staging,name);
                Directory.CreateDirectory(Path.GetDirectoryName(copy)!);
                if (!File.Exists(file)) throw new InvalidDataException($"缺少 {name}，请在 VS 重新生成。");
                File.Copy(file,copy);
                if (FileHash(copy)!=hash)
                    throw new InvalidDataException($"{name} 与生成记录不符，请在 VS 重新生成。");
            }
            VerifySources(project,record,sources);
            if (!File.Exists(record) || !lines.SequenceEqual(File.ReadAllLines(record)))
                throw new InvalidDataException("工程正在重新生成，请在完成后重试。");
            var version=Digest(staging);
            var dest=Path.Combine(root,version);
            using var lease=Hold(root,version);
            if (!Directory.Exists(dest)) Directory.Move(staging,dest);
            // Validate the frozen copy, its SDK and entry type before a restart
            // is allowed to stop the running process.
            Load(id,root,version);
            Program.Send(new {op="verified",version});
            return 0;
        }
        finally { if (Directory.Exists(staging)) Directory.Delete(staging,true); }
    }
}
