import AppKit

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 诊断：打印当前进程的所有窗口，定位「窗口不出现」的原因。
public enum WindowProbe {
    public static func dump() {
        let app = NSApplication.shared
        print("activationPolicy=\(app.activationPolicy().rawValue)  isActive=\(app.isActive)")
        print("windows=\(app.windows.count)")
        for (i, w) in app.windows.enumerated() {
            print("  [\(i)] title=\(w.title) visible=\(w.isVisible) frame=\(w.frame) level=\(w.level.rawValue) content=\(w.contentView != nil)")
        }
    }
}

#endif
