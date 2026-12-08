import SwiftUI
import AppKit
import BypassDomain
import BypassNet
import BypassService

/// 诊断入口。
///
/// 与 `AppEntry`（产品门面）刻意分开：这些方法只给 DevTools 的
/// --flowprobe / --successprobe / --seedtask 用，不参与正常业务。
/// 放在单独命名空间里，避免产品门面被调试代码污染，
/// 也让「哪些是调试接口」一目了然。
#if DEBUG
// ⚠️ 整个文件只在 DEBUG 构建里编译。
//
// 为什么必须这样做：这里的 runFlowProbe 会把 autoSubmit 设为 true
// 并调用 engine.startAll()，**在真实账号上下真单**。
// 之前它被编译进了 release 二进制，等于任何人都能通过
//   BypassMac --flowprobe
// 触发真实下单（我自己的 3 张未支付订单就是这么产生的）。
//
// BypassUI 是产品依赖的模块，光把 BypassDevTools 从
// BypassMac 的 dependencies 里摘掉不够——必须在这里用
// #if DEBUG 把它挡在 release 之外。

@MainActor
public enum AppDiagnostics {

    public static func seedTask() async { await AppState.shared.seedDemoTask() }

    /// 诊断用：真实数据流审计（查询→建任务→引擎→下单→界面状态）。
    /// 结果写到 /tmp/bypass-flow.txt。
    public static func runFlowProbe() async {
        let app = AppState.shared
        let path = "/tmp/bypass-flow.txt"
        func emit(_ s: String) {
            let line = s + "\n"
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
        }
        try? "".write(toFile: path, atomically: true, encoding: .utf8)

        emit("═══ 0. 初始 ═══")
        emit("  onSuccess 已挂: \(app.engine.onSuccess != nil)")

        emit("═══ 1. 加载车站 + 查询 ═══")
        await app.stations.loadIfNeeded(using: app.http)
        guard let f = app.stations.station(name: "北京"),
              let t = app.stations.station(name: "上海") else {
            emit("  ❌ 车站加载失败"); return
        }
        app.fromText = f.name; app.toText = t.name
        app.condition.fromStation = f
        app.condition.toStation = t
        await app.query()
        emit("  results=\(app.results.count)  err=\(app.lastQueryError ?? "-")")
        guard let pick = app.results.first else { emit("  ❌ 无车次"); return }
        emit("  选中: \(pick.trainCode) \(pick.fromStation)→\(pick.toStation) canBuy=\(pick.canWebBuy)")
        emit("  该车席别: \(pick.seats.map { "\($0.type.displayName)=\($0.text)" }.joined(separator: " "))")

        emit("═══ 2. 乘客 ═══")
        await app.loadPassengers()
        emit("  乘客 \(app.passengers.count) 人")
        guard var p = app.passengers.first else { emit("  ❌ 无乘客"); return }
        p.isSelected = true
        emit("  使用: \(p.name)")

        emit("═══ 3. 建任务 ═══")
        var task = GrabTask(name: "\(pick.trainCode) \(pick.fromStation)→\(pick.toStation)",
                            condition: app.condition,
                            trains: [pick.trainCode],
                            seats: [.ze],
                            passengers: [p],
                            pinnedFrom: pick.fromStation,
                            pinnedTo: pick.toStation)
        task.interval = 0.5
        task.autoSubmit = true
        app.engine.addTask(task)
        emit("  tasks=\(app.engine.tasks.count)  interval=\(task.interval)")

        emit("═══ 4. 启动 ═══")
        app.engine.startAll()

        var grabbed = false
        for i in 1...40 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            let cur = app.engine.tasks.first
            if cur?.status == .success {
                grabbed = true
                emit("  第 \(i) 轮 → success")
                break
            }
            if i % 8 == 0 {
                emit("  第 \(i) 轮: \(cur?.status.display ?? "?") tries=\(cur?.attempts ?? 0) \(cur?.lastMessage ?? "-")")
            }
        }

        emit("═══ 5. 结果 ═══")
        emit("  引擎抢到: \(grabbed)")
        emit("  showSuccessBanner: \(app.showSuccessBanner)")
        emit("  lastSuccess: \(app.lastSuccess.map { "\($0.trainCode)/\($0.orderId)" } ?? "nil")")
        emit("  pendingOrders: \(app.pendingOrders.count)")
        emit("  results 带单号: \(app.results.filter { !$0.orderId.isEmpty }.count)")

        if grabbed && app.showSuccessBanner {
            emit("  ✅ 全链路通")
        } else if grabbed {
            emit("  ❌ 断点：抢到但横幅未置位")
        } else {
            emit("  ⚠️ 未抢到")
        }
        app.engine.stopAll(reason: "probe")
    }

    public static func triggerSuccessForTest(orderId: String) -> Bool {
        let app = AppState.shared
        guard let cb = app.engine.onSuccess else { return false }
        var train = TrainResult(
            secretStr: "", trainCode: "G801", trainNo: "",
            fromTelecode: "VNP", toTelecode: "AOH",
            fromStation: "北京南", toStation: "上海虹桥",
            startTime: "08:00", arriveTime: "12:30", duration: "04:30",
            canWebBuy: "Y", trainDate: "20261209",
            fromStationNo: "01", toStationNo: "02",
            trainLocation: "", useTime: "04:30", seats: [])
        train.orderId = ""
        let task = GrabTask(name: "G801 北京南→上海虹桥",
                            condition: QueryCondition(),
                            trains: ["G801"], seats: [.ze],
                            passengers: [])
        cb(task, train, .ze, orderId)
        return true
    }

    /// 诊断用：读当前 App 内提示状态
    public static func successBannerState() -> String {
        let a = AppState.shared
        return "banner=\(a.showSuccessBanner) "
             + "lastSuccess=\(a.lastSuccess == nil ? "nil" : "有") "
             + "pending=\(a.pendingOrders.count) "
             + "onSuccess=\(a.engine.onSuccess != nil)"
    }
}

#endif
