import Foundation
import BypassUI

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 真实数据流审计入口。具体逻辑在 AppEntry（需要访问 AppState 内部状态）。
public enum FlowProbe {
    @MainActor
    public static func run() async {
        await AppDiagnostics.runFlowProbe()
    }
}

#endif
