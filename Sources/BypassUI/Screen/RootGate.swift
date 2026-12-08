import SwiftUI
import BypassDomain
import BypassNet
import BypassService

/// 根视图：登录门。
///
/// 未登录时只显示登录页，登录成功后才进入主界面。
/// 这是产品要求的硬门禁——之前的「查询无需登录」不再适用。
struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        Group {
            if app.isLoggedIn || DebugFlags.skipLogin {
                ContentView()
                    .transition(.opacity)
            } else {
                LoginGateView()
                    .transition(.opacity)
            }
        }
        .animation(DS.Motion.standard, value: app.isLoggedIn)
        .onChange(of: app.isLoggedIn) { logged in
            guard logged else { return }
            Task {
                await app.loadPassengers()
                // 登录后若有预置查询，交给 AppState 自己执行，
                // 避免 UI 层引用入口层的调试符号。
                await app.runPendingAutoQuery()
            }
        }
        // --skiplogin 调试路径：isLoggedIn 不会变 true，
        // 上面的 onChange 不触发，预置查询就永远不跑。
        .task {
            if DebugFlags.skipLogin {
                await app.runPendingAutoQuery()
            }
        }
    }
}
