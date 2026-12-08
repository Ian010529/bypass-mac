import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 搜索准确性审计：把 App 的解析/过滤结果与 12306 原始响应逐条对照。
///
/// 目的：回答「用户搜汕尾→广州南，看到的结果是不是 12306 官方返回」。
public enum SearchAudit {
    public static func run(_ from: String, _ to: String) -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)

            guard let f = store.stations.first(where: { $0.name == from }),
                  let t = store.stations.first(where: { $0.name == to }) else {
                print("❌ 找不到车站 \(from) / \(to)")
                sem.signal(); return
            }
            print("请求: \(f.name)(\(f.telecode)) → \(t.name)(\(t.telecode))\n")

            var cond = QueryCondition()
            cond.fromStation = f
            cond.toStation = t
            cond.date = Date().addingTimeInterval(86400)

            let svc = TicketService(http: http)
            let probe: TicketService.RawProbe
            do {
                probe = try await svc.queryRaw(cond)
            } catch {
                print("❌ 原始请求失败: \(error.localizedDescription)")
                sem.signal(); return
            }

            print("=== 12306 原始返回 ===")
            print("HTTP \(probe.status)   行数 \(probe.rows.count)   映射 \(probe.map.count) 条\n")

            // 原始层面的终到站分布
            var rawTo: [String: Int] = [:]
            for r in probe.rows where r.count > 7 {
                let name = probe.map[r[7]] ?? r[7]
                rawTo[name, default: 0] += 1
            }
            print("--- 原始数据里的终到站分布 ---")
            for (n, c) in rawTo.sorted(by: { $0.value > $1.value }) {
                print("  \(n): \(c) 趟")
            }

            // 客户端解析 + 过滤
            let parsed = (try? await svc.query(cond)) ?? []
            let filtered = TicketService.filter(parsed, by: cond)
            print("\n--- 客户端 ---")
            print("  解析 \(parsed.count) 趟 → 过滤后 \(filtered.count) 趟")

            var cliTo: [String: Int] = [:]
            for x in filtered { cliTo[x.toStation, default: 0] += 1 }
            for (n, c) in cliTo.sorted(by: { $0.value > $1.value }) {
                print("  \(n): \(c) 趟")
            }

            let dropped = Set(rawTo.keys).subtracting(Set(cliTo.keys))
            if !dropped.isEmpty {
                print("\n⚠️ 客户端完全没有这些终到站: \(dropped.sorted())")
            }

            // 用户最关心的：搜「广州南」时，是否只出现终到广州南的车
            let exact = filtered.filter { $0.toStation == to }
            print("\n--- 精确匹配「\(to)」---")
            print("  \(exact.count) / \(filtered.count) 趟终到站是「\(to)」")
            if exact.count != filtered.count {
                let others = Set(filtered.map(\.toStation)).subtracting([to])
                print("  ⚠️ 其余终到站: \(others.sorted())")
            }

            // 抽样展示前 8 行原始字段，确认字段位置没解析错
            print("\n--- 原始行抽样（车次/发车/到达/终到码→名/历时）---")
            for r in probe.rows.prefix(8) where r.count > 10 {
                let toCode = r[7]
                print("  \(r[3])  \(r[8]) → \(r[9])  \(toCode)→\(probe.map[toCode] ?? "?")  \(r[10])")
            }

            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
