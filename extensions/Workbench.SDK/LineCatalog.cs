using System.Text.Json;

namespace Workbench.SDK;

/// <summary>由工作台为选择运行时目录的工程生成。现场结构变化后复用相同程序，重新校验现场绑定。</summary>
[AttributeUsage(AttributeTargets.Assembly)]
public sealed class RuntimeCatalogAttribute : Attribute { }

/// <summary>本次运行已校验的产线目录。仅枚举产线工站，不包含离散设备。</summary>
public static class LineCatalog
{
    private sealed class Line(JsonElement line) : ProductionLine(line.Text("id"),line.Text("name"),line.Text("deviceId"))
    {
        private readonly IReadOnlyList<Station> stations=Array.AsReadOnly(line.GetProperty("stations").EnumerateArray()
            .Select(s=>new Station(line.Text("id"),s.Text("id"),s.Text("name"),s.Text("deviceId"))
            {
                ParameterBindings=s.GetProperty("paramBindings").EnumerateObject()
                    .Where(p=>p.Value.ValueKind==JsonValueKind.String && !string.IsNullOrEmpty(p.Value.GetString()))
                    .ToDictionary(p=>p.Name,p=>p.Value.GetString()!,StringComparer.Ordinal).AsReadOnly()
            }).ToArray());
        private readonly IReadOnlyList<LineParameter> parameters=Array.AsReadOnly(line.GetProperty("params").EnumerateArray()
            .Select(p=>new LineParameter(line.Text("id"),p.Text("id"),p.Text("name"),p.Text("unit"))
                { MasterVariableId=p.Text("variableKey") }).ToArray());
        public override IReadOnlyList<Station> GetStations()=>stations;
        public override IReadOnlyList<LineParameter> GetParameters()=>parameters;
    }

    private static IReadOnlyList<ProductionLine> lines=[];
    internal static void Load(JsonElement values) =>
        lines=Array.AsReadOnly(values.EnumerateArray().Select(l=>(ProductionLine)new Line(l)).ToArray());
    /// <summary>获取所有产线的只读快照。</summary>
    public static IReadOnlyList<ProductionLine> GetAll()=>lines;
    /// <summary>用现场 ID 获取产线，无此产线时抛出异常。</summary>
    public static ProductionLine GetById(string id)=>lines.Single(l=>l.Id==id);
}
