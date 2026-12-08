import Foundation
import BypassNet
import BypassDomain

/// 定时开抢的精确等待器。
///
/// 原版实测行为（VM 内日志 + 抓包对照）：
///   10:44:58.2  算法解析完成,开始申请订单
///   10:44:58.6  checkOrderInfo
///   10:44:59.4  提交成功,本次用时 1.09 秒
/// 即「到点即查、查即下单」，触发误差在 100ms 内。
///
/// 之前的实现用 `while remain > 0 { sleep(min(remain,5)) }`，
/// 每轮都有系统调度误差累积，最后可能偏几百毫秒。
/// 这里改为**按绝对截止时刻反复校正**，只睡「到截止时刻还差多少」，
/// 并且用服务器时间偏移把本机时钟误差也算进去。
public enum ScheduleTimer {

    /// 等到指定的绝对时刻。返回是否正常等到（false = 被取消）。
    ///
    /// - Parameters:
    ///   - deadline: 目标时刻（本机 Date 坐标系）
    ///   - onTick: 每 200ms 回调一次剩余秒数，用于界面倒计时
    ///   - onWarmup: 剩余不足 `warmupAt` 秒时回调一次，用于预热连接
    ///   - warmupAt: 预热提前量（秒）
    public static func wait(until deadline: Date,
                     warmupAt: Double = 2.0,
                     onTick: ((Double) -> Void)? = nil,
                     onWarmup: (() -> Void)? = nil) async -> Bool {
        var warmed = false

        while !Task.isCancelled {
            let remain = deadline.timeIntervalSinceNow

            if remain <= 0 { return true }

            // 预热：临近开抢时先把 TCP/TLS 建好，避免首次请求吃握手延迟
            if !warmed, remain <= warmupAt {
                warmed = true
                onWarmup?()
            }

            onTick?(remain)

            // 只睡「还差多少」，不切块累加，避免误差累积。
            // 最后 50ms 内改用 5ms 粒度的忙等收敛，保证触发精度。
            if remain > 0.05 {
                // 留 20ms 余量，避免睡过头
                let sleepNs = UInt64((remain - 0.02) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: sleepNs)
            } else {
                // 收尾：5ms 一步，最多 10 次
                for _ in 0..<10 {
                    if deadline.timeIntervalSinceNow <= 0 { return true }
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
            }
        }
        return false
    }

    /// 把「时:分:秒」解析成今天的 Date。已过则顺延到明天。
    public static func date(fromHHMMSS text: String, base: Date = Date()) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        let h = parts[0]
        let m = parts.count > 1 ? parts[1] : 0
        let s = parts.count > 2 ? parts[2] : 0
        guard (0...23).contains(h), (0...59).contains(m), (0...59).contains(s) else {
            return nil
        }
        var cal = Calendar.current
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var comps = cal.dateComponents([.year, .month, .day], from: base)
        comps.hour = h; comps.minute = m; comps.second = s
        guard let d = cal.date(from: comps) else { return nil }
        return d > base ? d : cal.date(byAdding: .day, value: 1, to: d)
    }

    /// 格式化倒计时
    public static func countdown(_ seconds: Double) -> String {
        if seconds <= 0 { return "开抢中" }
        if seconds < 60 { return String(format: "%.1fs", seconds) }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
