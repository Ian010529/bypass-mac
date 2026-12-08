import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 查某车次在原始数据里的出发站/到达站，判断下单会用到哪个。
public enum TrainLookup {
    public static func run(_ from: String, _ to: String, codes: [String]) -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)
            guard let f = store.stations.first(where: { $0.name == from }),
                  let t = store.stations.first(where: { $0.name == to }) else {
                print("车站找不到"); sem.signal(); return
            }
            var c = QueryCondition()
            c.fromStation = f; c.toStation = t
            c.date = Date().addingTimeInterval(86400 * 2)
            c.includeSameCityStations = true
            let svc = TicketService(http: http)
            guard let p = try? await svc.queryRaw(c) else { print("失败"); sem.signal(); return }

            for code in codes {
                print("=== \(code) ===")
                var found = false
                for r in p.rows where r.count > 7 && r[3] == code {
                    let f6 = p.map[r[6]] ?? r[6], f7 = p.map[r[7]] ?? r[7]
                    let f4 = p.map[r[4]] ?? r[4], f5 = p.map[r[5]] ?? r[5]
                    print("  [6,7] 实际出发/到达 = \(f6) → \(f7)")
                    print("  [4,5] 查询边界     = \(f4) → \(f5)")
                    print("  [8,9] 时刻 = \(r[8]) → \(r[9])")
                    found = true
                }
                if !found { print("  未找到") }
                print()
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
