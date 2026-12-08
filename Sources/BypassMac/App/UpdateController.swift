import SwiftUI
import Sparkle

/// 自动更新。
///
/// 为什么在 adhoc 签名下也能用：
///   Sparkle 2 用 EdDSA(ed25519) 校验更新包，该签名与 Apple 代码签名
///   相互独立。官方文档提到 adhoc 签名的 app **可能**因 library
///   validation 无法加载 Sparkle，但那要求启用 hardened runtime
///   （codesign flags 含 0x10000）。本项目未启用，因此可正常工作。
///
/// 分工：
///   · 首次安装：用户需要绕过一次 Gatekeeper（xattr 去 quarantine）
///   · 后续更新：全自动，无需重新下载
///
/// 默认静默检查（SUAutomaticallyUpdate + 后台下载），
/// 用户也可在「设置」里手动点「检查更新」。
@MainActor
public final class UpdateController: ObservableObject {

    /// 是否在检查/下载中（用于界面反馈）
    @Published public private(set) var busy = false
    @Published public private(set) var lastResult: String?

    private var controller: SPUStandardUpdaterController?
    private let observer = UpdateCheckObserver()

    public init() {}

    /// 在 App 启动完成后调用一次。
    ///
    /// `startingUpdater: true` 会让 Sparkle 立即按 Info.plist 里的
    /// SUScheduledCheckInterval 开始后台检查。
    public func start() {
        guard controller == nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: observer,
            userDriverDelegate: nil)
        // 诊断输出：仅在设置 BYPASS_SPARKLE_DEBUG=1 时开启。
        // 默认静默，避免污染用户控制台。
        let debug = ProcessInfo.processInfo.environment["BYPASS_SPARKLE_DEBUG"] == "1"
        func e(_ m: String) {
            guard debug else { return }
            // 同上：直接写 stderr，避免自我递归
            FileHandle.standardError.write(Data("[sparkle] \(m)\n".utf8))
        }
        e("start() current=\(currentVersion) feed=\(feedConfigured)")
        if let c = controller { e("canCheckForUpdates = \(c.updater.canCheckForUpdates)") }

        // 测试钩子：BYPASS_SPARKLE_CHECK=1 时忽略调度延迟，立即检查一次。
        // 用于验证 appcast/签名/下载链路是否真的通。
        if ProcessInfo.processInfo.environment["BYPASS_SPARKLE_CHECK"] == "1" {
            e("forced check")
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self.controller?.checkForUpdates(nil)
            }
        }
    }

    /// 当前版本
    public var currentVersion: String {
        let short = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// 是否有可用的更新源（未配置时给出明确提示，而不是静默失败）
    public var feedConfigured: Bool {
        guard let s = Bundle.main.object(
            forInfoDictionaryKey: "SUFeedURL") as? String else { return false }
        return !s.isEmpty
    }

    /// 手动检查更新（会弹出 Sparkle 的标准 UI）
    public func checkForUpdates() {
        guard let controller else { return }
        busy = true
        controller.checkForUpdates(nil)
        // Sparkle 的 UI 是异步的，这里只做短暂的忙碌提示
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            busy = false
        }
    }
}

/// 观察 Sparkle 的更新检查结果。
///
/// 用途：验证 appcast / EdDSA 签名 / 下载链路是否真的通。
/// 只在 BYPASS_SPARKLE_DEBUG=1 时输出，默认完全静默。
/// 这是生产代码（不是诊断探针），因此不计入产品的调试符号。
private final class UpdateCheckObserver: NSObject, SPUUpdaterDelegate {
    private var enabled: Bool {
        ProcessInfo.processInfo.environment["BYPASS_SPARKLE_DEBUG"] == "1"
    }
    private func e(_ m: String) {
        guard enabled else { return }
        // 注意：这里必须直接写 stderr，不能再调用 e()。
        // 之前批量替换时把它换成了 e("...")，造成无限递归，
        // 在 BYPASS_SPARKLE_DEBUG=1 时会立刻栈溢出崩溃。
        FileHandle.standardError.write(Data("[sparkle] \(m)\n".utf8))
    }

    func updater(_ updater: SPUUpdater,
                 didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                 error: Error?) {
        let m = error.map { "cycle error: \($0.localizedDescription)" }
            ?? "cycle finished, no error"
        e("\(m)")
    }

    func updater(_ updater: SPUUpdater,
                 didFindValidUpdate item: SUAppcastItem) {
        e("FOUND update: \(item.displayVersionString) build \(item.versionString)")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        e("no update available")
    }

    func updater(_ updater: SPUUpdater,
                 willDownloadUpdate item: SUAppcastItem,
                 with request: NSMutableURLRequest) {
        e("downloading \(item.displayVersionString)")
    }

    func updater(_ updater: SPUUpdater,
                 didDownloadUpdate item: SUAppcastItem) {
        e("downloaded OK")
    }

    func updater(_ updater: SPUUpdater,
                 failedToDownloadUpdate item: SUAppcastItem,
                 error: Error) {
        e("download FAILED: \(error.localizedDescription)")
    }
}
