import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 验证「我的订单」数据流：待支付 + 候补 + 历史。
public enum OrdersProbe {
    static let path = "/tmp/bypass-orders.txt"
    static func emit(_ s: String) {
        let line = s + "\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            try? "".write(toFile: path, atomically: true, encoding: .utf8)
            _ = CookieStore.shared.restore()
            let http = HttpSession()
            let wl = WaitlistService(http: http)
            wl.logger = { lvl, txt, _ in emit("[" + lvl.rawValue + "] " + txt) }

            emit("=== 服务和配置 ===")
            let cfg = ServerConfigService(http: http)
            await cfg.refreshIfStale()
            emit("queryUrl = " + (cfg.current?.queryUrl ?? "nil"))
            emit("生效路径 = " + (cfg.effectiveQueryPath ?? "nil（用默认池）"))

            emit("=== 候补订单 ===")
            let orders = await wl.listReserveOrders()
            emit("候补单数: " + String(orders.count))
            for o in orders {
                emit("  单号 " + o.reserveNo)
                emit("  状态 " + o.statusName + "（待支付=" + String(o.awaitingPayment) + "）")
                emit("  成功率 " + o.rate + "%  截止 " + o.realizeLimitTime)
                emit("  预付 " + o.prepayAmount)
                for t in o.trains {
                    emit("  车次 " + t.trainCode + " " + t.fromStation + "→" + t.toStation
                         + " " + t.seatName + " " + t.startTime + "-" + t.arriveTime
                         + " ¥" + t.price)
                }
                for p in o.passengers {
                    emit("  乘车人 " + p.name + "（" + p.ticketType + "）")
                }
            }
            if orders.isEmpty { emit("（无候补单）") }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
