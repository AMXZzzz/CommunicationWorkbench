using System.IO;
using System.Text.Json;
using Workbench.SDK;

namespace Workbench.Host;

internal sealed partial class Deployment
{
    private const int RecentPerProject=3;

    private static bool IsVersion(string version) => version.Length==64 && version.All(Uri.IsHexDigit);

    // Keep locks outside the hashed tree. Sharing allows multiple inspectors
    // or running instances. Pruning requires exclusive access to this version.
    private static string LeasePath(string root,string version) => Path.Combine(root,"."+version+".lease");
    internal static FileStream Hold(string root,string version,bool exclusive=false)
    {
        if (!IsVersion(version)) throw new InvalidDataException("运行版本标识无效");
        return new FileStream(LeasePath(root,version),FileMode.OpenOrCreate,FileAccess.ReadWrite,
            exclusive ? FileShare.None : FileShare.ReadWrite);
    }

    private static bool HasLink(DirectoryInfo directory)
    {
        if (directory.Attributes.HasFlag(FileAttributes.ReparsePoint)) return true;
        foreach (var entry in directory.EnumerateFileSystemInfos())
            if (entry.Attributes.HasFlag(FileAttributes.ReparsePoint) || entry is DirectoryInfo child && HasLink(child))
                return true;
        return false;
    }

    // Also recognize deployments from before protocol v2, but never infer
    // ownership from just the name of a directory or follow a junction.
    private static string? ProjectId(DirectoryInfo dir)
    {
        if (!IsVersion(dir.Name) || dir.Attributes.HasFlag(FileAttributes.ReparsePoint)) return null;
        var manifests=dir.EnumerateFiles("*.deps.json").Take(2).ToArray();
        if (manifests.Length!=1 || !File.Exists(Path.Combine(dir.FullName,"Workbench.SDK.dll"))) return null;
        var name=manifests[0].Name[..^".deps.json".Length];
        return File.Exists(Path.Combine(dir.FullName,name+".dll")) ? name : null;
    }

    internal static int Prune(JsonElement input)
    {
        var root=new DirectoryInfo(input.Text("runtime"));
        if (!root.Exists || root.Attributes.HasFlag(FileAttributes.ReparsePoint) ||
            !(root.Name=="Runtime" || (root.Parent?.Name=="Runtime" && root.Name.Length==20 &&
              root.Name.All(Uri.IsHexDigit) && !root.Parent.Attributes.HasFlag(FileAttributes.ReparsePoint)))) return 0;
        var pinned=input.GetProperty("retained").Deserialize<string[]>()!;
        if (!pinned.All(IsVersion)) return 0;
        var keep=pinned.ToHashSet(StringComparer.OrdinalIgnoreCase);
        var groups=root.EnumerateDirectories().Select(dir=>(Dir:dir,Id:ProjectId(dir)))
            .Where(x=>x.Id!=null).GroupBy(x=>x.Id,StringComparer.OrdinalIgnoreCase);
        int removed=0;
        foreach (var group in groups)
        {
            foreach (var (dir,id) in group.OrderByDescending(x=>x.Dir.CreationTimeUtc)
                         .ThenBy(x=>x.Dir.Name,StringComparer.Ordinal).Skip(RecentPerProject))
            {
                if (keep.Contains(dir.Name)) continue;
                try
                {
                    using (Hold(root.FullName,dir.Name,exclusive:true))
                    {
                        dir.Refresh();
                        if (!dir.Exists || dir.Parent?.FullName!=root.FullName || HasLink(dir) ||
                            ProjectId(dir)!=id || Digest(dir.FullName)!=dir.Name) continue;
                        Directory.Delete(dir.FullName,recursive:true);
                        ++removed;
                    }
                    File.Delete(LeasePath(root.FullName,dir.Name));
                }
                catch (IOException) { } // In use, moved or locked by another host.
                catch (UnauthorizedAccessException) { }
            }
        }
        Program.Send(new {op="pruned",removed});
        return 0;
    }
}
