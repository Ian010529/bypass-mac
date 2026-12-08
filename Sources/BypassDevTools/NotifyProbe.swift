import Foundation
import UserNotifications
import AppKit

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 诊断通知链路：bundle 判定、授权状态、实际投递。
public enum NotifyProbe {
    /// 写入文件，方便从 GUI 进程外部读取（GUI 进程的 stdout 通常不可见）
    /// 固定写入 /tmp，GUI 进程的 stdout/stderr 在这个环境里读不到。
    nonisolated(unsafe) private static var sink: URL? = {
        let p = ProcessInfo.processInfo.environment["BYPASS_PROBE_OUT"]
            ?? "/tmp/bypass-notify-probe.txt"
        try? "".write(toFile: p, atomically: true, encoding: .utf8)
        return URL(fileURLWithPath: p)
    }()

    nonisolated private static func emit(_ s: String) {
        FileHandle.standardError.write(Data((s + "\n").utf8))
        guard let url = sink, let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((s + "\n").utf8))
    }

    public static func run() async {
        emit("bundleIdentifier = \(Bundle.main.bundleIdentifier ?? "nil")")
        emit("bundleURL        = \(Bundle.main.bundleURL.path)")
        emit("pathExtension    = \(Bundle.main.bundleURL.pathExtension)")
        emit("进程是否 .app    = \(Bundle.main.bundleURL.pathExtension == "app")")
        emit("signature        = \("见 codesign 输出")")

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        emit("authorizationStatus = \(settings.authorizationStatus.rawValue) \(describe(settings.authorizationStatus))")
        emit("alertSetting     = \(settings.alertSetting.rawValue)")
        emit("soundSetting     = \(settings.soundSetting.rawValue)")
        emit("notificationCenterSetting = \(settings.notificationCenterSetting.rawValue)")

        // 尝试投递一条
        let content = UNMutableNotificationContent()
        content.title = "BypassMac 通知自检"
        content.body = "如果你看到这条，说明通知链路是通的"
        content.sound = .default
        let req = UNNotificationRequest(identifier: "selftest-\(UUID().uuidString)",
                                        content: content, trigger: nil)
        do {
            try await center.add(req)
            emit("✅ add(request) 成功，已提交系统")
        } catch {
            emit("❌ add(request) 失败: \(error.localizedDescription)")
        }
        // 给系统一点时间投递
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        emit("pending = \(pending.count) \(" delivered =") \(delivered.count)")
    }

    static func describe(_ s: UNAuthorizationStatus) -> String {
        switch s {
        case .notDetermined: return "(.notDetermined 还没申请过)"
        case .denied: return "(.denied 用户拒绝或被系统拦)"
        case .authorized: return "(.authorized 已授权)"
        case .provisional: return "(.provisional 临时授权)"
        case .ephemeral: return "(.ephemeral)"
        @unknown default: return "(未知)"
        }
    }
}

#endif
