import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG
public enum IdCheck {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let svc = TicketService(http: http)
            var c = QueryCondition()
            c.fromStation = Station(name:"汕尾", telecode:"OGQ", pinyin:"shanwei", short:"sw")
            c.toStation = Station(name:"广州", telecode:"GZQ", pinyin:"guangzhou", short:"gz")
            let all = (try? await svc.query(c)) ?? []
            print("车次 \(all.count)")
            var seen = [String: Int]()
            for t in all { seen[t.id, default: 0] += 1 }
            let dup = seen.filter { $0.value > 1 }
            print("重复 id 数: \(dup.count)")
            for (k,v) in dup.prefix(10) { print("  \(k) × \(v)") }
            if let f = all.first {
                print("样例: code=\(f.trainCode) start=\(f.startTime) id=\(f.id)")
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
