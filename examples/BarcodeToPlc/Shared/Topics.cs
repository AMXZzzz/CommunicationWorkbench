using Workbench.SDK;

namespace Workshop;

/// <summary>所有扩展工程共用的事件。用 Publish 发布，用 Subscribe 订阅。</summary>
public static class Topics
{
    /// <summary>扫码枪收到的一帧完整条码，连续扫描相同条码也逐次发布。</summary>
    public static readonly Topic<string> 扫码完成 = new(nameof(扫码完成));

    /// <summary>产品到位时为 true，离开时为 false。</summary>
    public static readonly Topic<bool> 产品到位 = new(nameof(产品到位));

    /// <summary>检测工位返回的结果码。</summary>
    public static readonly Topic<int> 检测完成 = new(nameof(检测完成));

    /// <summary>当前启用的工单号。</summary>
    public static readonly Topic<string> 工单切换 = new(nameof(工单切换));
}
