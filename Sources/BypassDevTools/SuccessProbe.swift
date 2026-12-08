import Foundation
import BypassDomain
import BypassNet
import BypassService
import BypassUI

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 验证「抢到票 → App 内提示」这条链路。
///
/// 结论已确认：引擎的回调链是通的，问题在别处。
/// 这里保留工具，用于回归时确认 banner 是否置位。
public enum SuccessProbe {
    static let path = "/tmp/bypass-success-probe.txt"

    static func emit(_ s: String) {
        let line = s + "\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    @MainActor
    public static func run() async {
        try? "".write(toFile: path, atomically: true, encoding: .utf8)

        emit("① 触发前: \(AppDiagnostics.successBannerState())")
        let ok = AppDiagnostics.triggerSuccessForTest(orderId: "PROBE-TEST-123")
        emit("② 回调可用: \(ok)")

        // 让 SwiftUI 有机会处理 @Published
        try? await Task.sleep(nanoseconds: 500_000_000)
        emit("③ 触发后: \(AppDiagnostics.successBannerState())")

        let s = AppDiagnostics.successBannerState()
        emit(s.contains("banner=true") ? "✅ App 内横幅已置位"
                                       : "❌ App 内横幅未置位")
    }
}

#endif
