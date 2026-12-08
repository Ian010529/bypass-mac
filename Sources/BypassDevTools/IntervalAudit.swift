import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 实测「设定间隔」与「真实周期」的偏差。
///
/// 用同一个 GrabEngine 跑固定轮次，统计相邻查询的实际时间差。
public enum IntervalAudit {

    public static func run(_ pairs: [(TimeInterval, Bool)]) -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)
            guard let f = store.station(name: "北京"),
                  let t = store.station(name: "上海") else {
                print("车站缺失"); sem.signal(); return
            }

            print("设定间隔 | 快轮询 | 名义次/秒 | 实测次/秒 | 实测周期 | 偏差")
            print("---------|--------|-----------|-----------|----------|------")

            for (interval, fast) in pairs {
                http.minInterval = fast ? 0.02 : 0.25

                var cond = QueryCondition()
                cond.fromStation = f; cond.toStation = t
                cond.date = Date().addingTimeInterval(86400 * 6)
                cond.onlyCanBuy = false

                let svc = TicketService(http: http)
                // 预热，排除首次建连
                _ = try? await svc.query(cond)

                // 与 GrabEngine 相同的固定周期调度
                var stamps: [Date] = []
                let rounds = 12
                var nextAt = Date()
                for _ in 0..<rounds {
                    let now = Date()
                    if nextAt > now {
                        try? await Task.sleep(nanoseconds: UInt64(nextAt.timeIntervalSince(now) * 1_000_000_000))
                    }
                    stamps.append(Date())
                    _ = try? await svc.query(cond)
                    nextAt = max(nextAt.addingTimeInterval(interval), Date())
                }

                let periods = zip(stamps.dropFirst(), stamps).map { $0.timeIntervalSince($1) }
                let avg = periods.isEmpty ? 0 : periods.reduce(0, +) / Double(periods.count)
                let rate = avg > 0 ? 1 / avg : 0
                let nominal = 1 / (interval + 0.001)
                let dev = interval > 0 ? (avg - interval) / interval * 100 : 0
                print(String(format: "%7.0fms | %-6@ | %9.1f | %9.1f | %7.0fms | %+5.0f%%",
                             interval * 1000,
                             (fast ? "开" : "关") as NSString,
                             nominal, rate, avg * 1000, dev))
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
