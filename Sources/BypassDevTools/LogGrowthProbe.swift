import Foundation
import BypassDomain
import BypassNet
import BypassService

#if DEBUG
/// 量：20ms 轮询下日志增长速度，判断单日文件是否会失控。
public enum LogGrowthProbe {
    public static func run(_ seconds: Double = 20) -> Int32 {
        var done = false
        Task {
            let http = HttpSession()
            // 关键：真实 App 里 AppState 会挂 http.logger，
            // 每个请求都写一条 [NET] 行。探针必须复刻这一点，
            // 否则量出来的增长会严重偏低。
            nonisolated(unsafe) let store0 = Store.shared
            http.logger = { level, text, detail in
                store0.appendLog(LogEntry(level: level, text: text, detail: detail))
            }
            let store = StationStore.shared
            await store.loadIfNeeded(using: http)
            guard let f = store.station(name: "北京"),
                  let t = store.station(name: "上海") else { done = true; return }
            var cond = QueryCondition()
            cond.fromStation = f; cond.toStation = t

            let engine = await GrabEngine(http: http)
            var task = GrabTask(name: "logtest", condition: cond,
                                trains: ["ZZZ_NOT_EXIST"], seats: [.ze], passengers: [])
            task.interval = 0.02
            task.autoSubmit = false
            task.isEnabled = true
            await engine.addTask(task)

            let logURL = Store.shared.logFileURL()
            let before = (try? FileManager.default.attributesOfItem(
                atPath: logURL.path)[.size] as? Int) ?? 0
            print("起始大小: \(before ?? 0)")

            await engine.startAll()
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await engine.stopAll(reason: "probe")
            let tries = await engine.tasks.first?.attempts ?? 0
            print("实际轮询次数: \(tries)")

            let after = (try? FileManager.default.attributesOfItem(
                atPath: logURL.path)[.size] as? Int) ?? 0
            let grew = (after ?? 0) - (before ?? 0)
            let perHour = Double(grew) / seconds * 3600
            print(String(format: "%.0f 秒增长 %d 字节", seconds, grew))
            print(String(format: "推算每小时 %.1f MB", perHour / 1024 / 1024))
            print(String(format: "推算每天   %.1f MB", perHour * 24 / 1024 / 1024))
            done = true
        }
        let deadline = Date().addingTimeInterval(seconds + 60)
        while !done && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return 0
    }
}
#endif
