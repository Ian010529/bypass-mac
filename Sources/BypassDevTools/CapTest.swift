import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 登录链路探测：确认 12306 当前用哪种验证方式，以及图形验证码端点是否可用。
/// 只读，不登录、不下单。
public enum CapTest {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        Task {
            let http = HttpSession()
            let login = LoginService(http: http)
            login.logger = { lvl, msg, detail in
                print("  [\(lvl.rawValue)] \(msg)\(detail.map { " | \($0)" } ?? "")")
            }

            print("=== 1. 初始化会话 ===")
            do { try await login.initSession() } catch {
                print("  ⚠️ \(error.localizedDescription)")
            }

            print("\n=== 2. 登录配置（决定验证方式）===")
            do {
                let r = try await http.get(EP.base + "/otn/login/conf",
                                           referer: EP.loginInit)
                if let d = (r.json as? [String: Any])?["data"] as? [String: Any] {
                    for k in ["is_login_passCode", "is_login_slide",
                              "is_uam_login", "is_sweep_login"] {
                        print("  \(k) = \(d[k] ?? "<无此字段>")")
                    }
                } else {
                    print("  ⚠️ 无法解析: \(r.text.prefix(200))")
                }
            } catch {
                print("  ❌ \(error.localizedDescription)")
            }

            print("\n=== 3. 已下线的图形验证码端点（确认现状）===")
            do {
                let r = try await http.get(EP.getPassCode, params: [
                    "module": "login", "rand": "sjrand",
                    "_": "\(Int(Date().timeIntervalSince1970 * 1000))"
                ], referer: EP.loginInit)
                print("  返回 \(r.data.count) 字节")
                print("  内容: \(r.text.prefix(200))")
            } catch {
                print("  ❌ \(error.localizedDescription)")
            }

            sem.signal()
        }
        sem.wait()
        return 0
    }
}

#endif
