import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 验证起售时间接口与缓存。
public enum SaleTimeProbe {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            // 按站名查询依赖车站表（站名→电报码），先加载
            await StationStore.shared.loadIfNeeded(using: http)
            let svc = SaleTimeService(http: http)
            svc.logger = { lvl, txt, _ in print("[\(lvl.rawValue)] \(txt)") }

            let t0 = Date()
            await svc.loadIfNeeded()
            print(String(format: "首次加载耗时 %.2fs，%d 站", Date().timeIntervalSince(t0), svc.count))

            let t1 = Date()
            await svc.loadIfNeeded()
            print(String(format: "第二次调用 %.4fs（应命中内存）", Date().timeIntervalSince(t1)))

            for name in ["北京南", "北京", "上海虹桥", "上海", "广州南", "汕尾"] {
                if let s = svc.saleTime(station: name) {
                    let passed = s.hasPassedToday() ? "今日已过" : "今日未到"
                    let next = s.nextFireDate().map { d in
                        let f = DateFormatter()
                        f.dateFormat = "MM-dd HH:mm"
                        f.timeZone = QueryCondition.railTimeZone
                        return f.string(from: d)
                    } ?? "-"
                    print("  \(name)\t\(s.hhmm)\t\(passed)\t下次 \(next)")
                } else {
                    print("  \(name)\t未找到")
                }
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
