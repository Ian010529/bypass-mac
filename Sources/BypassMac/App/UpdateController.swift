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

    public init() {}

    /// 在 App 启动完成后调用一次。
    ///
    /// `startingUpdater: true` 会让 Sparkle 立即按 Info.plist 里的
    /// SUScheduledCheckInterval 开始后台检查。
    public func start() {
        guard controller == nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil)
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
