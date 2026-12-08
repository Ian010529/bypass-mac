import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

public enum OrderCheck {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            _ = CookieStore.shared.restore()
            let q = OrderQueryService(http: http)
            do {
                let pending = await q.noCompleteOrders()
                print("未完成订单: \(pending.count) 条")
                for o in pending {
                    print("  订单号 \(o.orderId)")
                    print("    \(o.trainDate) \(o.trainCode)  \(o.fromStation) → \(o.toStation)")
                    print("    \(o.startTime)-\(o.arriveTime)  \(o.seatTypeName)  \(o.passengerNames)")
                }
            } catch {
                print("查询失败: \(error.localizedDescription)")
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
