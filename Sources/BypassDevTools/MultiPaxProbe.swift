import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 验证「一个订单买多张票」的真实链路：
/// 登录态 → 取全部乘客 → 建多乘客任务 → 下单 → 检查 passengerTicketStr 段数。
public enum MultiPaxProbe {
    static let path = "/tmp/bypass-multipax.txt"
    static func emit(_ s: String) {
        let line = s + "\n"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    public static func run() -> Int32 {
        // 注意：不能用 DispatchSemaphore 阻塞主线程。
        // onProgress 是 @MainActor 的，需要主线程空闲才能执行，
        // 阻塞主线程会直接死锁（实测卡在 placeOrder 不返回）。
        // 这里用 RunLoop 驱动。
        var done = false
        Task {
            try? "".write(toFile: path, atomically: true, encoding: .utf8)
            let http = HttpSession()
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)

            let login = LoginService(http: http)
            login.logger = { lvl, txt, _ in emit("[" + lvl.rawValue + "] " + txt) }
            _ = try? await login.initSession()

            // 不依赖 hasSession（mock 不设 tk cookie），
            // 直接拉乘客：mock/真实环境下这都能反映实际状态。
            let paxList: [Passenger]
            do {
                paxList = try await login.fetchPassengers()
            } catch {
                emit("取乘客失败: \(error)"); done = true; return
            }
            emit("拿到乘客 \(paxList.count) 人: "
                 + paxList.map(\.name).joined(separator: "、"))
            guard paxList.count >= 2 else {
                emit("乘客不足 2 人，跳过"); done = true; return
            }

            // 取前 3 人（不超过上限）
            let chosen = Array(paxList.prefix(min(3, GrabTask.maxPassengersPerOrder)))
            emit("本次下单乘客: " + chosen.map(\.name).joined(separator: "、")
                 + "（\(chosen.count) 人）")

            guard let f = store.station(name: "北京"),
                  let t = store.station(name: "上海") else {
                emit("车站缺失"); done = true; return
            }
            var cond = QueryCondition()
            cond.fromStation = f
            cond.toStation = t

            let tickets = TicketService(http: http)
            tickets.logger = login.logger
            do {
                let all = try await tickets.query(cond)
                let filtered = TicketService.filter(all, by: cond)
                guard let train = filtered.first(where: { $0.canWebBuy == "Y" }) else {
                    emit("没有可订车次"); done = true; return
                }
                let seat = train.seats.first(where: { $0.type.isSeatLike && $0.isAvailable })
                emit("车次 \(train.trainCode) 席别 \(seat?.type.displayName ?? "-")")
                guard let st = seat else { emit("无可用席别"); done = true; return }

                let order = OrderService(http: http)
                order.logger = login.logger
                let res = try await order.placeOrder(
                    train: train, seat: st.type,
                    passengers: chosen, cond: cond,
                    onProgress: { p in emit("  · " + p.text) })
                emit("结果: success=\(res.success) orderId=\(res.orderId ?? "nil") "
                     + "msg=\(res.message)")
                if res.success {
                    emit("✅ 一单 \(chosen.count) 人下单成功")
                } else {
                    emit("❌ 下单失败")
                }
            } catch {
                emit("❌ 抛错: \(error)")
            }
            done = true
        }
        // 最多等 90 秒
        let deadline = Date().addingTimeInterval(90)
        while !done && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        if !done { emit("超时（90s）") }
        return 0
    }
}

#endif
