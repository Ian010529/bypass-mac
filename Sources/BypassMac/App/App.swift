import SwiftUI
import AppKit
import BypassDomain
import BypassUI
#if DEBUG
import BypassDevTools
#endif

/// 应用委托：在窗口出现之前完成启动流程。
///
/// 这里只做三件事：激活 App、摆放窗口、触发启动。
/// 具体的业务初始化与调试预置都下沉到 AppEntry / DevTools，
/// 入口本身不直接接触 AppState 的内部字段。
final class AppDelegate: NSObject, NSApplicationDelegate {

    /// 自动更新控制器（Sparkle）。整个进程只有一个实例。
    /// @MainActor 类型不能在 nonisolated 存储属性里同步初始化，
    /// 因此用 lazy + MainActor 访问。
    @MainActor lazy var updateController = UpdateController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 关键顺序：**先激活 App，再摆窗口**。
        //
        // 之前把 activate 放在「找到窗口之后」，如果那一刻
        // NSApplication.windows 还是空的就直接 return，
        // 激活不执行；而未激活的进程 SwiftUI 不会创建 WindowGroup 窗口，
        // 于是永远没有窗口（实测 windows=0）。
        NSApp.activate(ignoringOtherApps: true)

        positionWindow(attempt: 0)

        Task { @MainActor in
            await AppEntry.bootstrap()
            #if DEBUG
            await DevSeeds.applyIfNeeded()
            #endif
            // 启动 Sparkle：按 Info.plist 的 SUScheduledCheckInterval 后台检查。
            // 没有配置 SUFeedURL 时它什么都不做，不会报错。
            await MainActor.run {
                self.updateController.start()
                // 把「检查更新」能力注入 UI 层。
                // BypassUI 不依赖 Sparkle（模块边界），所以走这个钩子。
                AppEntry.setUpdateHook(version: self.updateController.currentVersion) {
                    [weak self] in self?.updateController.checkForUpdates()
                }
            }
        }
    }

    /// 把窗口摆到可见区域中央，并按需应用调试用的宽度/外观。
    /// SwiftUI 建窗时机不确定，因此重试若干次。
    private func positionWindow(attempt: Int) {
        let all = NSApplication.shared.windows
        let win = all.first(where: { $0.isVisible && $0.contentView != nil })
            ?? all.first(where: { $0.contentView != nil })

        #if DEBUG
        if ProcessInfo.processInfo.environment["BYPASS_WINDEBUG"] == "1" {
            WindowProbe.dump()
        }
        #endif

        guard let screen = NSScreen.main, let win else {
            if attempt < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self.positionWindow(attempt: attempt + 1)
                }
            }
            return
        }

        let vis = screen.visibleFrame
        #if DEBUG
        let w = DevSeeds.windowWidth ?? min(1180, vis.width * 0.86)
        #else
        let w = min(1180, vis.width * 0.86)
        #endif
        let h = min(780, vis.height * 0.86)
        let x = vis.midX - w / 2
        let y = vis.midY - h / 2

        #if DEBUG
        if let name = DevSeeds.appearance {
            let ap = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
            NSApp.appearance = ap
            win.appearance = ap
            win.contentView?.appearance = ap
        }
        #endif

        win.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        // 有时 SwiftUI 建好的窗口停在 hidden 状态（onscreen=false），
        // 需要显式 orderFront + 激活进程才会真正上屏。
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // 再兜一次：若仍在屏外，等一拍重试。
        // 实测 SwiftUI 建窗偶尔会晚一帧，第一次 makeKey 还没上屏。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !win.isVisible || win.isMiniaturized {
                win.deminiaturize(nil)
                win.orderFrontRegardless()
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppEntry.persist()
    }
}

struct BypassMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("分流抢票 · Mac") {
            AppEntry.Root()
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
