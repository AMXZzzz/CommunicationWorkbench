using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.Loader;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Workbench.SDK;

namespace Workbench.Host;

// One worker per deployment. Resolve package assemblies beside the published DLL,
// sharing the SDK identity and session with the host.
internal sealed class Deployment(string assembly) : AssemblyLoadContext
{
    private readonly AssemblyDependencyResolver resolver = new(assembly);
    protected override Assembly? Load(AssemblyName name)
    {
        var sdk = typeof(Extension).Assembly;
        var identity = sdk.GetName();
        if (name.Name == identity.Name)
        {
            if (name.Version != identity.Version)
                throw new FileLoadException($"扩展引用的 SDK {name.Version} 与当前 SDK {identity.Version} 不一致，请重新编译工程");
            return sdk;
        }
        var path = resolver.ResolveAssemblyToPath(name);
        return path == null ? null : LoadFromAssemblyPath(path);
    }
    protected override IntPtr LoadUnmanagedDll(string name) =>
        resolver.ResolveUnmanagedDllToPath(name) is { } path ? LoadUnmanagedDllFromPath(path) : IntPtr.Zero;

    // Fingerprint only project inputs. IDE metadata and build outputs change on every build.
    private static IEnumerable<string> Inputs(string directory)
    {
        foreach (var file in Directory.EnumerateFiles(directory)) yield return file;
        foreach (var dir in Directory.EnumerateDirectories(directory))
        {
            if (Path.GetFileName(dir).ToLowerInvariant() is "bin" or "obj" or ".git" or ".vs" or ".vscode") continue;
            if (File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint))
            {
                yield return dir; // A linked tree cannot be safely cached.
                continue;
            }
            foreach (var file in Inputs(dir)) yield return file;
        }
    }

    private static string Digest(string root, bool source = false)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        // The linked event source lives beside the solutions, outside Inputs(root).
        // Hash it before and after publishing, just like the extension's own code.
        var topics = Path.GetFullPath(Path.Combine(root, "..", "Shared", "Topics.cs"));
        if (source && !File.Exists(topics))
            throw new FileNotFoundException("找不到 Shared/Topics.cs，请恢复共享事件源码后重新编译。");
        var files = source
            ? Inputs(root).Append(topics)
            : Directory.EnumerateFiles(root,"*",SearchOption.AllDirectories);
        foreach (var file in files.Order(StringComparer.Ordinal))
        {
            if (source && File.GetAttributes(file).HasFlag(FileAttributes.ReparsePoint)) return "";
            var relative = Path.GetRelativePath(root,file);
            hash.AppendData(Encoding.UTF8.GetBytes(relative+"\0"));
            // Qt regenerates documentation when the operator edits a note or a project description.
            if (source && relative=="Workbench.g.cs")
            {
                var code = File.ReadLines(file).Where(line=>!line.TrimStart().StartsWith("//",StringComparison.Ordinal));
                hash.AppendData(SHA256.HashData(Encoding.UTF8.GetBytes(string.Join("\n",code))));
                continue;
            }
            using var stream = File.OpenRead(file);
            hash.AppendData(SHA256.HashData(stream));
        }
        return Convert.ToHexString(hash.GetHashAndReset());
    }

    internal static Type Load(JsonElement input)
    {
        var version = input.Text("version");
        var root = Path.Combine(input.Text("runtime"),version);
        if (version.Length!=64 || !version.All(Uri.IsHexDigit) || Digest(root)!=version)
            throw new InvalidDataException("编译文件已变化，请工程师重新编译");
        var dll = Path.Combine(root,input.Text("id")+".dll");
        var assembly = new Deployment(dll).LoadFromAssemblyPath(dll);
        var sdk = typeof(Extension).Assembly.GetName();
        var reference = assembly.GetReferencedAssemblies().FirstOrDefault(a=>a.Name==sdk.Name);
        if (reference!=null && reference.Version!=sdk.Version)
            throw new InvalidDataException($"工程引用 SDK {reference.Version}，当前为 {sdk.Version}，请重新编译并授权");
        var types = assembly.GetTypes();
        var entries = types.Where(t => !t.IsAbstract && typeof(Extension).IsAssignableFrom(t)).ToArray();
        if (entries.Length==1) return entries[0];
        throw new InvalidOperationException("每个工程需要一个继承 Workbench.SDK.Extension 的非抽象入口类");
    }

    internal static async Task<int> Build(JsonElement input)
    {
        var id = input.Text("id");
        var root = input.Text("runtime");
        var debug = input.GetProperty("debug").GetBoolean();
        var source = input.Text("source");
        var sourceHash = Digest(source, source:true);
        if (!debug && sourceHash.Length>0 && input.TryGetProperty("cachedSource",out var cached) && cached.GetString()==sourceHash)
        {
            var previous = input.Text("cachedVersion");
            var path = Path.Combine(root,previous);
            if (previous.Length==64 && previous.All(Uri.IsHexDigit) && Directory.Exists(path) && Digest(path)==previous)
            {
                Program.Send(new {op="built",version=previous,sourceHash,reused=true});
                return 0;
            }
        }
        var staging = Directory.CreateDirectory(Path.Combine(root,Guid.NewGuid().ToString("N"))).FullName;
        try
        {
            using var child = new Process {
                StartInfo = new ProcessStartInfo("dotnet") {
                    WorkingDirectory=source, UseShellExecute=false, CreateNoWindow=true,
                    RedirectStandardOutput=true, RedirectStandardError=true, RedirectStandardInput=true,
                    StandardOutputEncoding=Encoding.UTF8,StandardErrorEncoding=Encoding.UTF8,
                    ArgumentList={"publish",Path.Combine(id,id+".csproj"),"--nologo","-c",debug?"Debug":"Release",
                        "-o",staging,"-p:DebugType=portable","-p:SelfContained=false","-p:NuGetAudit=false"}
                }
            };
            child.StartInfo.Environment["DOTNET_CLI_UI_LANGUAGE"]="en-US";
            child.StartInfo.Environment["DOTNET_CLI_FORCE_UTF8_ENCODING"]="1";
            child.OutputDataReceived += (_,e)=>{if(e.Data!=null) Console.Error.WriteLine(e.Data);};
            child.ErrorDataReceived += (_,e)=>{if(e.Data!=null) Console.Error.WriteLine(e.Data);};
            child.Start();
            child.StandardInput.Close();
            child.BeginOutputReadLine();
            child.BeginErrorReadLine();
            var done=child.WaitForExitAsync();
            if(await Task.WhenAny(done,Task.Run(Console.ReadLine))!=done)
            {
                if(!child.HasExited) child.Kill(true);
                await done;
                return 2;
            }
            await done;
            if(child.ExitCode!=0 || !File.Exists(Path.Combine(staging,id+".dll")))
                throw new InvalidDataException("编译失败，请检查 .NET SDK、编译输出及程序集名称");
            if (sourceHash!=Digest(source, source:true))
                throw new InvalidDataException("编译期间源码发生变化，请保存后重试");
            var version=Digest(staging);
            var dest=Path.Combine(root,version);
            if(!Directory.Exists(dest)) Directory.Move(staging,dest);
            else if(Digest(dest)!=version) throw new InvalidDataException("已有编译目录损坏，请检查 "+dest);
            Program.Send(new {op="built",version,sourceHash,reused=false});
            return 0;
        }
        finally { if(Directory.Exists(staging)) Directory.Delete(staging,true); }
    }
}
