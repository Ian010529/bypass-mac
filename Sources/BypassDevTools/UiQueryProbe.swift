import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 复刻 UI 里点「查询」的完整路径，逐步打印。
public enum UiQueryProbe {
    public static func run(_ from: String, _ to: String) -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)
            print("① 车站表: \(store.stations.count) 个")

            guard let f = store.station(name: from),
                  let t = store.station(name: to) else {
                print("❌ 找不到车站 \(from) / \(to)"); sem.signal(); return
            }
            print("② \(f.name)(\(f.telecode)) 市=\(f.city) → \(t.name)(\(t.telecode)) 市=\(t.city)")

            var c = QueryCondition()
            c.fromStation = f
            c.toStation = t
            print("③ isValid=\(c.isValid) 同城模式=\(c.includeSameCityStations)")

            let svc = TicketService(http: http)
            do {
                let all = try await svc.query(c)
                print("④ 原始解析: \(all.count) 趟")
                let filtered = TicketService.filter(all, by: c)
                print("⑤ 过滤后: \(filtered.count) 趟")
                if filtered.isEmpty && !all.isEmpty {
                    print("⚠️ 全被过滤掉，抽查前 5 条为什么被拒：")
                    for tr in all.prefix(5) {
                        let fromOk = TicketService.stationInScope(tr.fromStation, f, c)
                        let toOk = TicketService.stationInScope(tr.toStation, t, c)
                        let lookup = StationStore.shared.station(name: tr.fromStation)
                        print("   \(tr.trainCode) \(tr.fromStation)(查表=\(lookup?.city ?? "nil"))→\(tr.toStation)")
                        print("      出发在范围=\(fromOk)  到达在范围=\(toOk)  canBuy=\(tr.canWebBuy)")
                    }
                }
                for tr in filtered.prefix(3) {
                    print("   · \(tr.trainCode) \(tr.startTime)→\(tr.arriveTime) \(tr.fromStation)→\(tr.toStation)")
                }
            } catch {
                print("❌ query 抛错: \(error.localizedDescription)")
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
