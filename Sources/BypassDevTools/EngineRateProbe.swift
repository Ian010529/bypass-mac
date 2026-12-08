import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 用真实 GrabEngine 跑一段，读它自己的 recentPeriods，
/// 验证「界面显示的数字」与「实际调度」一致。
///
/// 注意：GrabEngine 是 MainActor 隔离的，这里全程 async、不用信号量，
/// 否则在 MainActor 上阻塞主线程会死锁（已踩过）。
public enum EngineRateProbe {
    @MainActor
    public static func run(_ intervals: [TimeInterval]) async {
        let http = HttpSession()
        http.minInterval = 0.02
        let store = StationStore.shared
        await store.loadIfNeeded(using: http)
        guard let f = store.station(name: "北京"),
              let t = store.station(name: "上海") else {
            print("车站缺失"); return
        }

        print("设定 | 引擎自报周期 | 引擎自报频率 | 偏差")
        print("-----|--------------|--------------|------")
        for iv in intervals {
            let engine = GrabEngine(http: http)
            var cond = QueryCondition()
            cond.fromStation = f; cond.toStation = t
            cond.date = Date().addingTimeInterval(86400 * 6)
            cond.onlyCanBuy = false
            var task = GrabTask(name: "probe", condition: cond,
                                trains: [], seats: [.ze], passengers: [])
            task.interval = iv
            task.autoSubmit = false
            engine.addTask(task)

            engine.startAll()
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            engine.stopAll(reason: "probe")

            if let p = engine.tasks.first?.measuredPeriod,
               let r = engine.tasks.first?.measuredRate {
                let dev = (p - iv) / iv * 100
                print(String(format: "%4.0fms | %10.0fms | %10.1f/s | %+5.0f%%",
                             iv * 1000, p * 1000, r, dev))
            } else {
                print(String(format: "%4.0fms | 样本不足", iv * 1000))
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }
}

#endif
