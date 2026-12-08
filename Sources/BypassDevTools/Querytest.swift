import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 真实 12306 查询测试：完整走 init → 查询，验证端到端。
/// 用法: --querytest [出发站] [到达站] [日期偏移天数]
public enum QueryTest {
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
        let a = CommandLine.arguments
        let fromName = a.count > 2 ? a[2] : "北京"
        let toName   = a.count > 3 ? a[3] : "上海"
        let offset   = a.count > 4 ? (Int(a[4]) ?? 14) : 14

        let http = HttpSession()
        // 支持 --proxytest 环境变量指定代理，用于验证 TLS 指纹假设
        if let ph = ProcessInfo.processInfo.environment["BYPASS_TEST_PROXY_HOST"],
           let pp = Int(ProcessInfo.processInfo.environment["BYPASS_TEST_PROXY_PORT"] ?? "") {
            var px = ProxySetting()
            px.kind = .http
            px.host = ph
            px.port = pp
            px.trustProxyCert = true
            http.proxy = px
            print("   代理: \(ph):\(pp)")
        }
        http.logger = { lv, txt, det in
            print("   [\(lv.rawValue)] \(txt)" + (det.map { "  | \($0.prefix(160))" } ?? ""))
        }

        print("== 真实查询测试 \(fromName) → \(toName) ==")
        CookieStore.shared.restore()

        do {
            // 1) 建立会话（拿 JSESSIONID 等）
            _ = try? await http.get(EP.loginInit)
            let initRes = try await http.get(EP.leftTicketInit)
            print("   leftTicket/init → \(initRes.statusCode) cookies=\(http.cookieSummary)")

            // 2) 车站
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)
            let f = store.station(name: fromName) ?? store.station(telecode: fromName)
            let t = store.station(name: toName) ?? store.station(telecode: toName)
            guard let f, let t else {
                print("   ❌ 找不到车站 \(fromName)/\(toName)")
                return 1
            }
            print("   车站: \(f.name)(\(f.telecode)) → \(t.name)(\(t.telecode))")

            let date = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
            let ds = df.string(from: date)
            print("   日期: \(ds)")

            // 3) 查询（走 TicketService，含端点回退与 c_url 跟随）
            var cond = QueryCondition(date: date)
            cond.fromStation = f
            cond.toStation = t

            let svc = TicketService(http: http)
            svc.logger = { lv, txt, det in
                print("   [\(lv.rawValue)] \(txt)" + (det.map { "  | \($0.prefix(140))" } ?? ""))
            }
            let trains = try await svc.query(cond)
            print("   ✅ 查询到 \(trains.count) 趟车次")
            for tr in trains.prefix(6) {
                let seats = tr.seats.filter { $0.type.isSeatLike && !$0.text.isEmpty }
                    .map { "\($0.type.displayName)=\($0.text)" }.joined(separator: " ")
                print("      \(tr.trainCode) \(tr.startTime)→\(tr.arriveTime) \(tr.duration)  \(seats)")
            }
            return trains.isEmpty ? 1 : 0
        } catch {
            print("   ❌ \(error.localizedDescription)")
            return 1
        }
    }
}

#endif
