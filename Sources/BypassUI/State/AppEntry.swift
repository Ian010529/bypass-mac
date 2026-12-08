import SwiftUI
import AppKit
import BypassDomain
import BypassNet
import BypassService

/// 界面层对外的唯一入口门面。
///
/// 可执行 target 只依赖这一个类型，不必知道 AppState / 各 View 的内部结构。
/// 这样 UI 内部可以自由重构而不影响入口，也让「哪些能力对外」显式可查。
@MainActor
public enum AppEntry {

    /// 幂等启动：加载配置、车站、尝试免扫码恢复登录。
    public static func bootstrap() async {
        await AppState.shared.bootstrapIfNeeded()
    }

    /// 根视图：未登录显示登录门，登录后显示主界面。
    public struct Root: View {
        public init() {}
        public var body: some View {
            RootView()
                .environmentObject(AppState.shared)
                .frame(minWidth: 760, idealWidth: 1100,
                       minHeight: 560, idealHeight: 760)
        }
    }

    // ── 供调试参数使用的最小操作面 ──

    public static var isLoggedIn: Bool { AppState.shared.isLoggedIn }
    public static var condition: QueryCondition {
        get { AppState.shared.condition }
        set { AppState.shared.condition = newValue }
    }
    public static var fromText: String {
        get { AppState.shared.fromText }
        set { AppState.shared.fromText = newValue }
    }
    public static var toText: String {
        get { AppState.shared.toText }
        set { AppState.shared.toText = newValue }
    }
    public static var selection: String {
        get { AppState.shared.selection.rawValue }
        set { if let n = AppState.NavItem(rawValue: newValue) { AppState.shared.selection = n } }
    }

    public static func loadStations() async {
        await AppState.shared.stations.loadIfNeeded(using: AppState.shared.http)
    }
    public static func station(named name: String) -> Station? {
        AppState.shared.stations.station(name: name)
    }
    public static func query() async { await AppState.shared.query() }
    public static func loadPassengers() async { await AppState.shared.loadPassengers() }
    public static func persist() { AppState.shared.persist() }

    /// 注入「检查更新」能力。由入口层在 Sparkle 就绪后调用。
    /// UI 层不直接依赖 Sparkle，保持模块边界。
    public static func setUpdateHook(version: String, check: @escaping () -> Void) {
        AppState.versionText = version
        AppState.onCheckUpdates = check
    }


    /// 诊断用：直接触发一次「出票成功」，验证 App 内提示链路。
    @discardableResult


    /// 设置「登录后自动执行的预置查询」。传 "出发|到达"。
    ///
    /// 注意：不能只记下来等别人来调 —— 预置参数在 bootstrap 之后才设置，
    /// 而视图的 .task 早已跑过，两边时序对不上就永远不会执行。
    /// 这里在设置后立刻尝试一次；若此时尚未就绪，留给 RootGate 兜底。
    public static func setPendingAutoQuery(_ spec: String?) {
        AppState.pendingAutoQuerySpec = spec
        guard let spec, !spec.isEmpty else { return }
        Task { @MainActor in
            // 让 bootstrap 先跑完（车站表/登录态就绪）
            try? await Task.sleep(nanoseconds: 300_000_000)
            await AppState.shared.runPendingAutoQuery()
        }
    }
}
