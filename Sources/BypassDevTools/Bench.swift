import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 查询性能基准：测「新建连接」与「复用连接」两种情况的真实每轮耗时。
/// 用法：BypassMac --bench 北京 上海 7
public enum Bench {
    /// 定时精度测试：测 ScheduleTimer.wait 的实际触发误差
    public static func sched() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            print("定时精度测试（目标误差 < 50ms）\n")
            for (i, target) in [0.3, 0.5, 1.0, 2.0].enumerated() {
                let deadline = Date().addingTimeInterval(target)
                let t0 = Date()
                let ok = await ScheduleTimer.wait(until: deadline, warmupAt: 0.5)
                let actual = Date().timeIntervalSince(t0)
                let err = (actual - target) * 1000
                print(String(format: "  #%d 目标 %.2fs  实际 %.3fs  误差 %+.1f ms  %@",
                             i+1, target, actual, err, ok ? "✅" : "❌取消"))
            }
            print("\n完成")
            sem.signal()
        }
        sem.wait()
        return 0
    }

    /// 轮询速率实测：对 mock 连续查询 N 次，统计真实周期
    public static func pollRate(_ n: Int = 30, interval: Double = 0.02) -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let base = ProcessInfo.processInfo.environment["BYPASS_BASE_URL"]
                ?? "https://kyfw.12306.cn"
            let http = HttpSession()
            http.minInterval = interval
            let svc = TicketService(http: http)
            var cond = QueryCondition()
            cond.fromStation = Station(name: "北京南", telecode: "VNP", pinyin: "beijingnan", short: "bjn")
            cond.toStation = Station(name: "上海虹桥", telecode: "AOH", pinyin: "shanghaihongqiao", short: "shhq")
            cond.date = Date().addingTimeInterval(86400 * 2)
            print("目标 \(base)  间隔 \(Int(interval*1000))ms  共 \(n) 次\n")
            var gaps: [Double] = []
            var prev: Date?
            for i in 0..<n {
                let t0 = Date()
                _ = try? await svc.query(cond)
                let now = Date()
                if let p = prev { gaps.append(now.timeIntervalSince(p)) }
                prev = now
                if i < 5 || i >= n-3 {
                    print(String(format: "  #%02d  %.1f ms", i+1, now.timeIntervalSince(t0)*1000))
                }
            }
            if !gaps.isEmpty {
                let avg = gaps.reduce(0,+)/Double(gaps.count)
                print(String(format: "\n平均周期 %.1f ms  →  %.1f 次/秒",
                             avg*1000, 1.0/avg))
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }

    public static func run() -> Int32 {
        let args = CommandLine.arguments
        let from = args.count > 2 ? args[2] : "北京"
        let to   = args.count > 3 ? args[3] : "上海"
        let days = args.count > 4 ? (Int(args[4]) ?? 7) : 7

        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var code: Int32 = 1

        Task {
            let http = HttpSession()
            let stations = StationStore.shared
            await stations.loadIfNeeded(using: http)

            guard let f = stations.station(name: from),
                  let t = stations.station(name: to) else {
                print("找不到车站")
                code = 1; sem.signal(); return
            }

            var cond = QueryCondition()
            cond.fromStation = f
            cond.toStation = t
            cond.date = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()

            let svc = TicketService(http: http)
            svc.logger = { _, m, _ in
                if m.contains("端点") { print("  \(m)") }
            }

            print("基准：\(from)→\(to)  日期 \(cond.dateString)\n")

            // 预热一次（建立连接 + 车站/会话初始化）
            _ = try? await svc.query(cond)

            var times: [Double] = []
            for i in 1...8 {
                let t0 = Date()
                do {
                    let r = try await svc.query(cond)
                    let ms = Date().timeIntervalSince(t0) * 1000
                    times.append(ms)
                    print(String(format: "  #%d  %6.1f ms   %d 趟", i, ms, r.count))
                } catch {
                    print("  #\(i)  失败: \(error.localizedDescription)")
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            if times.count >= 3 {
                let sorted = times.sorted()
                let med = sorted[sorted.count/2]
                print(String(format: "\n中位 %.1f ms   最小 %.1f ms   最大 %.1f ms",
                             med, sorted.first!, sorted.last!))
                print(String(format: "单任务理论频率 %.1f 次/秒", 1000/med))
                print(String(format: "若间隔设 250ms，实际周期 ≈ %.0f ms → %.1f 次/秒",
                             250+med, 1000/(250+med)))
            }
            code = 0
            sem.signal()
        }
        sem.wait()
        return code
    }
}

#endif
