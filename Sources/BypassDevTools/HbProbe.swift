import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 探查真实余票行里「候补」是怎么标记的。
public enum HbProbe {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)
            let pairs = [("北京","上海"), ("上海","北京"), ("广州","长沙"),
                         ("深圳","武汉"), ("汕尾","广州南")]
            let svc = TicketService(http: http)
            var probe: TicketService.RawProbe? = nil
            var usedPair = ""
            outer: for (fn, tn) in pairs {
                for dayOffset in [1, 2, 3, 7] {
                    guard let f = store.stations.first(where: { $0.name == fn }),
                          let t = store.stations.first(where: { $0.name == tn }) else { continue }
                    var c = QueryCondition()
                    c.fromStation = f; c.toStation = t
                    c.date = Date().addingTimeInterval(86400 * Double(dayOffset))
                    c.includeSameCityStations = true
                    guard let pr = try? await svc.queryRaw(c) else { continue }
                    // 找字段[1] 不是"预订"的行
                    let unusual = pr.rows.filter { $0.count > 11 && $0[1] != "预订" }
                    if !unusual.isEmpty {
                        probe = pr; usedPair = "\(fn) → \(tn) day+\(dayOffset)"
                        print("找到非『预订』标记：\(usedPair)\n")
                        break outer
                    }
                    if probe == nil { probe = pr; usedPair = "\(fn) → \(tn) day+\(dayOffset)" }
                }
            }
            guard let probe else { print("全部查询失败"); sem.signal(); return }
            print("样本: \(usedPair)  共 \(probe.rows.count) 行\n")

            // 打印字段 1（按钮文字）与 11（canWebBuy）的取值分布
            var f1: [String: Int] = [:]
            var f11: [String: Int] = [:]
            for r in probe.rows where r.count > 11 {
                f1[r[1], default: 0] += 1
                f11[r[11], default: 0] += 1
            }
            print("字段[1] 分布（按钮文字）:")
            for (k, v) in f1.sorted(by: { $0.value > $1.value }) { print("  \(k.isEmpty ? "<空>" : k): \(v)") }
            print("\n字段[11] 分布（canWebBuy）:")
            for (k, v) in f11.sorted(by: { $0.value > $1.value }) { print("  \(k.isEmpty ? "<空>" : k): \(v)") }

            // 找出「无票」的行，看它们各字段长什么样
            // 搜索所有行、所有字段里是否出现「候补」
            print("\n=== 全字段搜索「候补」 ===")
            var hbCount = 0
            for r in probe.rows {
                for (i, v) in r.enumerated() where v.contains("候补") {
                    print("  \(r[3]) [\(i)] = \(v)")
                    hbCount += 1
                    if hbCount > 15 { break }
                }
                if hbCount > 15 { break }
            }
            if hbCount == 0 { print("  ❌ 没有任何字段包含「候补」") }

            // 席位列（20..33）出现过的所有不同取值
            print("\n=== 席位列 20..40 的取值种类 ===")
            var valKinds: [Int: Set<String>] = [:]
            for r in probe.rows where r.count > 40 {
                for i in 20...40 {
                    if i < r.count {
                        let v = r[i].trimmingCharacters(in: .whitespaces)
                        if !v.isEmpty { valKinds[i, default: []].insert(v) }
                    }
                }
            }
            for i in valKinds.keys.sorted() {
                let vs = valKinds[i]!
                let brief = vs.sorted().prefix(6).joined(separator: ",")
                print("  [\(i)] \(vs.count) 种: \(brief)")
            }

            // 交叉分析：字段[37] 与「是否全部无票」的关系
            print("\n=== 字段[37] 与余票状态交叉 ===")
            var cross: [String: [String: Int]] = [:]   // f37 -> [allSoldOut: count]
            for r in probe.rows where r.count > 37 {
                let seatIdx = [20,23,26,28,29,30,31,32]
                let vals = seatIdx.compactMap { $0 < r.count ? r[$0].trimmingCharacters(in: .whitespaces) : nil }
                                          .filter { !$0.isEmpty }
                let hasNum = vals.contains { Int($0) != nil }
                let hasYou = vals.contains("有")
                let anyAvail = hasNum || hasYou
                let key = anyAvail ? "有票" : "全无票"
                cross[r[37], default: [:]][key, default: 0] += 1
            }
            for (f37, m) in cross.sorted(by: { $0.key < $1.key }) {
                print("  [37]=\(f37.isEmpty ? "<空>":f37)  →  \(m.map { "\($0.key):\($0.value)" }.sorted().joined(separator: "  "))")
            }

            // 字段[34] 与 [35] 的含义推测：[34]=全部席别, [35]=支持候补的席别?
            print("\n=== [34] 全部席别 vs [35] 另一列表（前 12 行）===")
            for r in probe.rows.prefix(12) where r.count > 35 {
                print("  \(r[3])  [34]=\(r[34])  [35]=\(r[35])  [37]=\(r[37])")
            }

            print("\n=== 无票行（二等座为「无」或空）的完整字段 ===")
            var shown = 0
            for r in probe.rows where r.count > 35 {
                let ze = r[30].trimmingCharacters(in: .whitespaces)   // 二等座
                if ze == "无" || ze.isEmpty {
                    print("--- \(r[3]) \(r[8])→\(r[9]) ---")
                    for (i, v) in r.enumerated() where !v.isEmpty && i < 40 {
                        print("  [\(i)] \(v)")
                    }
                    shown += 1
                    if shown >= 2 { break }
                }
            }
            if shown == 0 { print("（当前没有无票车次，换日期试试）") }

            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
