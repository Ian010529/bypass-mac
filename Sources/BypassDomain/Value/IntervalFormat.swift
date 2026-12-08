import Foundation

/// 轮询间隔的显示/解析。
///
/// 原先这段逻辑写在 UI 的 `IntervalControl` 里，导致离线测试必须引用 UI 层。
/// 抽成 Domain 的纯函数后，测试与界面都能用，且不产生跨层依赖。
public enum IntervalFormat {

    /// 20 → "20ms"，500 → "500ms"，1 → "1s"，1.5 → "1.5s"
    public static func label(_ s: TimeInterval) -> String {
        if s < 1 { return "\(Int((s * 1000).rounded()))ms" }
        if s == s.rounded() { return "\(Int(s))s" }
        return String(format: "%.1fs", s)
    }

    /// "250ms" / "0.25s" / "0.25" 都解析为秒；无法解析返回 nil
    public static func parse(_ raw: String) -> TimeInterval? {
        let t = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasSuffix("ms") { return Double(t.dropLast(2)).map { $0 / 1000 } }
        if t.hasSuffix("s")  { return Double(t.dropLast()) }
        return Double(t)
    }
}
