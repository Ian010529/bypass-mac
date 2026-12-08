import Foundation
import BypassDomain
import BypassNet
import BypassService
import UserNotifications

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 端到端验证「抢到票 → 通知出现」。
///
/// 在 .app 内运行（裸二进制会崩），把每一步结果写文件。
public enum NotifyE2E {
    nonisolated(unsafe) private static var sink = URL(fileURLWithPath: "/tmp/bypass-notify-e2e.txt")

    nonisolated private static func emit(_ s: String) {
        print(s)
        guard let h = try? FileHandle(forWritingTo: sink) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((s + "\n").utf8))
    }

    public static func run() async {
        try? "".write(to: sink, atomically: true, encoding: .utf8)
        guard Notifier.shared.available else {
            emit("❌ 不在 .app 内，无法测通知")
            return
        }

        emit("可用性: \(Notifier.shared.available)")
        Notifier.shared.setup()
        let before = await UNUserNotificationCenter.current().notificationSettings()
        emit("授权状态(请求前): \(before.authorizationStatus.rawValue)")

        Notifier.shared.requestPermission()
        try? await Task.sleep(nanoseconds: 2_000_000_000)

        let after = await UNUserNotificationCenter.current().notificationSettings()
        emit("授权状态(请求后): \(after.authorizationStatus.rawValue) "
             + "alert=\(after.alertSetting.rawValue) sound=\(after.soundSetting.rawValue)")

        // 关键：模拟「App 在前台时抢到票」
        emit("── 前台投递测试 ──")
        let start = await UNUserNotificationCenter.current().deliveredNotifications()
        emit("投递前 delivered=\(start.count)")

        Notifier.shared.notify(title: "抢票成功（自检）",
                               body: "G801 二等座 订单 SELF-TEST")
        try? await Task.sleep(nanoseconds: 2_500_000_000)

        let end = await UNUserNotificationCenter.current().deliveredNotifications()
        emit("投递后 delivered=\(end.count)")
        for n in end.prefix(3) {
            emit("   · \(n.request.content.title) / \(n.request.content.body)")
        }
        if end.count > start.count {
            emit("✅ 通知已进入系统（前台横幅由 delegate 保证显示）")
        } else {
            emit("❌ 通知未进入系统")
        }
    }
}

#endif
