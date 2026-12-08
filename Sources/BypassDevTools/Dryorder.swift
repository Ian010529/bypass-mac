import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 下单链路干跑：执行 initDc → submitOrderRequest → checkOrderInfo → getQueueCount，
/// **不调用 confirmSingleForQueue**，因此不会占座、不产生订单。
///
/// 用途：在零风险前提下验证下单参数是否被 12306 接受。
/// 用法: --dryorder [出发站] [到达站] [日期偏移]
public enum DryOrder {
    public static func run() -> Int32 {
        nonisolated(unsafe) var code: Int32 = 1
        nonisolated(unsafe) var done = false
        Task.detached {
            code = await go()
            done = true
            CFRunLoopStop(CFRunLoopGetMain())
        }
        let dl = Date().addingTimeInterval(180)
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
        var failed = 0
        func step(_ ok: Bool, _ what: String, _ d: String = "") {
            print("  \(ok ? "✅" : "❌") \(what)\(d.isEmpty ? "" : "  — \(d)")")
            if !ok { failed += 1 }
        }

        print("== 下单链路干跑（不占座）\(fromName) → \(toName) ==")
        let restored = CookieStore.shared.restore()
        step(restored > 0, "恢复登录 cookie", "\(restored) 个")
        guard restored > 0 else { return 2 }

        _ = try? await http.get(EP.loginInit)
        _ = try? await http.get(EP.leftTicketInit)

        // 1. 查余票，挑一趟有票的
        let store = StationStore.shared
        await store.loadIfNeeded(using: http)
        guard let f = store.station(name: fromName) ?? store.station(telecode: fromName),
              let t = store.station(name: toName) ?? store.station(telecode: toName) else {
            print("   ❌ 找不到车站"); return 1
        }

        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date())!
        var cond = QueryCondition(date: date)
        cond.fromStation = f
        cond.toStation = t

        let tickets = TicketService(http: http)
        tickets.logger = { _, txt, _ in print("     · \(txt)") }
        let trains: [TrainResult]
        do { trains = try await tickets.query(cond) }
        catch { print("   ❌ 查询失败: \(error.localizedDescription)"); return 1 }
        step(!trains.isEmpty, "查询到车次", "\(trains.count) 趟")
        guard !trains.isEmpty else { return 1 }

        // 找一趟有座位余票的
        guard let pick = trains.first(where: { tr in
            tr.canWebBuy == "Y" && tr.seats.contains { $0.type.isSeatLike && $0.isAvailable }
        }) else {
            print("   ⚠️ 没有可购票的车次"); return 3
        }
        guard let seat = pick.seats.first(where: { $0.type.isSeatLike && $0.isAvailable }) else {
            print("   ⚠️ 无可售席别"); return 3
        }
        print("   选中: \(pick.trainCode) \(pick.startTime) \(seat.type.displayName)=\(seat.text)")

        // 乘客：选本人（isUserSelf）
        let login = LoginService(http: http)
        login.logger = { _, txt, _ in print("     · \(txt)") }
        let psgs = (try? await login.fetchPassengers()) ?? []
        guard let me = psgs.first(where: { !$0.allEncStr.isEmpty }) ?? psgs.first else {
            print("   ❌ 无乘客"); return 1
        }
        step(!me.allEncStr.isEmpty, "乘客带 allEncStr", "\(me.allEncStr.count) 字符")

        // 2. 下单链路（到 getQueueCount 为止）
        let order = OrderService(http: http)
        order.logger = { lv, txt, d in
            print("     [\(lv.rawValue)] \(txt)" + (d.map { " | \($0.prefix(150))" } ?? ""))
        }

        do {
            // 顺序照抓包：submitOrderRequest → initDc → checkOrderInfo
            var ctx = OrderService.Context()
            ctx = try await order.submit(train: pick, cond: cond, ctx: ctx)
            step(true, "submitOrderRequest 通过")

            ctx = try await order.initDc(into: ctx)
            step(!ctx.repeatToken.isEmpty, "initDc 拿到 REPEAT_SUBMIT_TOKEN",
                 String(ctx.repeatToken.prefix(16)) + "…")
            step(!ctx.keyCheckIsChange.isEmpty, "initDc 拿到 key_check_isChange",
                 String(ctx.keyCheckIsChange.prefix(16)) + "…")
            step(!ctx.leftTicketStr.isEmpty, "initDc 拿到 leftTicketStr",
                 "\(ctx.leftTicketStr.count) 字符")

            ctx = try await order.checkOrder(passengers: [me], seat: seat.type, ctx: ctx)
            step(true, "checkOrderInfo 通过")

            ctx = try await order.queueCount(train: pick, seat: seat.type, ctx: ctx)
            step(true, "getQueueCount 通过")

            print()
            print("  🎯 链路验证完成 —— 已执行到占座前一步，未产生任何订单")
            print("     若下一步 confirmSingleForQueue 被调用，即会真实占座")
        } catch {
            step(false, "下单链路", error.localizedDescription)
        }
        return failed == 0 ? 0 : 1
    }
}

#endif
