import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 检查 12306 返回行里的「实际出发站」是否等于用户查询的出发站。
public enum FromAudit {
    public static func run(_ from: String, _ to: String) -> Int32 {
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
            c.includeSameCityStations = true       // 抓原始数据时放宽，看全量
            let svc = TicketService(http: http)
            guard let p = try? await svc.queryRaw(c) else { print("失败"); sem.signal(); return }

            print("查询: \(from)(\(f.telecode)) → \(to)(\(t.telecode))")
            print("返回 \(p.rows.count) 行\n")

            var fromDist: [String: Int] = [:]
            for r in p.rows where r.count > 7 {
                let name = p.map[r[6]] ?? r[6]
                fromDist[name, default: 0] += 1
            }
            print("--- 实际出发站分布（字段[6]）---")
            for (n, c) in fromDist.sorted(by: { $0.value > $1.value }) {
                let mark = n == from ? " ✅" : " ❌"
                print("  \(n): \(c) 趟\(mark)")
            }

            // 过滤后
            let parsed = (try? await svc.query(c)) ?? []
            c.includeSameCityStations = true       // 用户实际看到的结果（默认含同城）
            let filtered = TicketService.filter(parsed, by: c)
            print("\n--- 过滤后 \(filtered.count) 趟 ---")
            var ff: [String: Int] = [:]
            for t in filtered { ff[t.fromStation, default: 0] += 1 }
            for (n, cnt) in ff.sorted(by: { $0.value > $1.value }) {
                let c = StationStore.shared.station(name: n)?.city ?? "?"
                print("  出发 \(n)(市=\(c)): \(cnt)")
            }
            var tt: [String: Int] = [:]
            for t in filtered { tt[t.toStation, default: 0] += 1 }
            for (n, cnt) in tt.sorted(by: { $0.value > $1.value }) {
                let c = StationStore.shared.station(name: n)?.city ?? "?"
                print("  到达 \(n)(市=\(c)): \(cnt)")
            }

            print("\n--- 前 10 行：字段[4][5] vs [6][7] ---")
            for r in p.rows.prefix(10) where r.count > 7 {
                let f4 = p.map[r[4]] ?? r[4], f5 = p.map[r[5]] ?? r[5]
                let f6 = p.map[r[6]] ?? r[6], f7 = p.map[r[7]] ?? r[7]
                print("  \(r[3])  [4,5]=\(f4)→\(f5)  [6,7]=\(f6)→\(f7)")
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
