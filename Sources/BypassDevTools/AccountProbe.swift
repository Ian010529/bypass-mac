import Foundation
import BypassDomain
import BypassNet
import BypassService

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

public enum AccountProbe {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            _ = CookieStore.shared.restore()
            let http = HttpSession()
            let login = LoginService(http: http)
            login.logger = { lvl, txt, _ in print("[" + lvl.rawValue + "] " + txt) }
            if let a = await login.fetchAccountInfo() {
                print("用户名: " + a.userName)
                print("问候语: " + a.regard)
                print("会员等级: " + a.memberLevel)
                print("国家: " + a.country + "  支持扫码: " + String(a.supportsQR))
            } else {
                print("未取到（可能未登录）")
            }
            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
