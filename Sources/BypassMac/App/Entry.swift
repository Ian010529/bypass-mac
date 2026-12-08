import Foundation
import AppKit
import BypassDomain
#if DEBUG
import BypassDevTools
#endif

/// 产品入口。
///
/// 只做两件事：解析调试参数、交给 SwiftUI 的 App 生命周期。
/// 业务初始化、窗口摆放、诊断子命令都在别处，入口保持极薄。
@main
enum Entry {
    static func main() {
        // 调试参数解析只在 DEBUG 构建里存在。
        // release 里根本不引用 DevSeeds，因此 --flowprobe /
        // --skiplogin / --seedtask 这些开关在产品版中不可达。
        #if DEBUG
        DevSeeds.configure(from: CommandLine.arguments)
        #endif

        // 必须先把进程声明成「常规 GUI 应用」。
        //
        // 从命令行直接运行可执行文件时，macOS 默认给的是
        // .prohibited(=2)，此时 NSApp.activate / makeKeyAndOrderFront
        // 全部无效，窗口虽然建好却永远 onscreen=false。
        // SwiftUI 的 App.main() 不会替我们改这个值，必须在它之前设。
        NSApplication.shared.setActivationPolicy(.regular)

        BypassMacApp.main()
    }
}
