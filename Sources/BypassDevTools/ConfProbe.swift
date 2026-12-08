import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

public enum ConfProbe {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let svc = ServerConfigService(http: http)
            svc.logger = { lvl, txt, _ in
                print("[" + lvl.rawValue + "] " + txt)
            }
            await svc.refreshIfStale()
            guard let c = svc.current else {
                print("未取到配置"); sem.signal(); return
            }
            print("---")
            print("queryUrl        = " + c.queryUrl)
            print("查询路径        = " + c.queryPath)
            print("预约票端点      = " + c.reservationQueryUrl)
            print("支持 uamtk 登录 = " + String(c.supportsUAMLogin))
            print("支持扫码登录    = " + String(c.supportsSweepLogin))
            print("需要图形验证码  = " + String(c.requiresPassCode))
            print("候补时间开关    = " + String(c.waitlistTimeSwitch))
            print("服务器时间文本  = " + c.serverTimeText)
            if let off = c.clockOffset() {
                print(String(format: "时钟偏移        = %+.0f ms", off * 1000))
            }
            print("生效查询路径    = " + (svc.effectiveQueryPath ?? "nil（用默认池）"))
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
