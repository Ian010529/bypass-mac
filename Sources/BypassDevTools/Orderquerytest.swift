import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 真实订单查询测试。用法: --ordertest
public enum OrderQueryTest {
    public static func run() -> Int32 {
        nonisolated(unsafe) var code: Int32 = 1
        nonisolated(unsafe) var done = false
        Task.detached {
            code = await go()
            done = true
            CFRunLoopStop(CFRunLoopGetMain())
        }
        let dl = Date().addingTimeInterval(90)
        while !done && Date() < dl {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return done ? code : 1
    }

    static func go() async -> Int32 {
        let http = HttpSession()
        http.logger = { lv, t, d in
            print("   [\(lv.rawValue)] \(t)" + (d.map { "  | \($0.prefix(160))" } ?? ""))
        }
        print("== 订单查询测试 ==")
        let restored = CookieStore.shared.restore()
        print("   恢复 cookie: \(restored) 个")
        guard restored > 0 else {
            print("   ⚠️ 无 cookie，请先在 App 里扫码登录一次")
            return 2
        }
        _ = try? await http.get(EP.loginInit)

        let q = OrderQueryService(http: http)
        q.logger = { lv, t, d in
            print("   [\(lv.rawValue)] \(t)" + (d.map { "  | \($0.prefix(200))" } ?? ""))
        }

        // 1) 未完成订单
        let pending = await q.noCompleteOrders()
        print("   未完成订单: \(pending.count) 条")
        for o in pending { print("      \(o.display)  \(o.passengerNames)") }

        // 2) 历史订单
        let list = await q.queryOrders(pageSize: 10)
        print("   历史订单: \(list.count) 条")
        for o in list.prefix(10) {
            print("      \(o.orderId)  \(o.display)  \(o.seatTypeName)  \(o.passengerNames)")
        }
        return 0
    }
}

#endif
