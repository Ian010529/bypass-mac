import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 登录链路验证：真实调用 createQR + pollQR，确认扫码前能正常出码与轮询。
/// 用法: ./BypassMac --logintest
public enum LoginTest {
    public static func run() -> Int32 {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var code: Int32 = 1
        Task {
            code = await go()
            sem.signal()
        }
        if sem.wait(timeout: .now() + 90) == .timedOut {
            print("❌ 超时"); return 1
        }
        return code
    }

    static func go() async -> Int32 {
        var failed = 0
        func check(_ ok: Bool, _ what: String, _ d: String = "") {
            print("  \(ok ? "✅" : "❌") \(what)\(d.isEmpty ? "" : "  — \(d)")")
            if !ok { failed += 1 }
        }

        let http = HttpSession()
        var lines: [String] = []
        http.logger = { level, text, _ in
            if level == .net || level == .warn || level == .error { lines.append("[\(level.rawValue)] \(text)") }
        }
        let login = LoginService(http: http)
        login.logger = { level, text, _ in
            lines.append("[\(level.rawValue)] \(text)")
        }

        print("== 登录链路验证 ==")
        print("\n[1] 会话初始化")
        try? await login.initSession()
        check(http.cookieSummary.contains("RAIL_DEVICEID"), "设备 cookie", http.cookieSummary)

        print("\n[2] 生成二维码")
        do {
            let b64 = try await login.createQR()
            check(!b64.isEmpty, "返回 base64", "\(b64.count) 字符")
            check(b64.count > 500, "二维码图片有内容")
            if let uuid = login.qrUUID {
                check(!uuid.isEmpty, "拿到 uuid", uuid)
            } else {
                check(false, "拿到 uuid")
            }
            // base64 能否解成 PNG
            var s = b64
            if let r = s.range(of: "base64,") { s = String(s[r.upperBound...]) }
            let data = Data(base64Encoded: s, options: .ignoreUnknownCharacters) ?? Data()
            let isPNG = data.count > 8 && data[0] == 0x89 && data[1] == 0x50
            check(isPNG, "解出 PNG 数据", "\(data.count) 字节")
        } catch {
            check(false, "createQR", error.localizedDescription)
        }

        print("\n[3] 轮询扫码状态（未扫码时应为 0）")
        if login.qrUUID != nil {
            do {
                let cont = try await login.pollQR()
                let st = login.state
                check(cont == true, "未扫码时应继续轮询")
                print("     状态: \(st), result_code 见下")
            } catch {
                check(false, "pollQR", error.localizedDescription)
            }
            // 再轮询一次，确认稳定
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            do {
                _ = try await login.pollQR()
                check(true, "第二次轮询正常")
            } catch {
                check(false, "第二次轮询", error.localizedDescription)
            }
        }

        print("\n=== 网络日志 ===")
        for l in lines.suffix(20) { print("   " + l) }

        print("\n" + String(repeating: "─", count: 46))
        print(failed == 0 ? "✅ 登录链路正常，可以扫码" : "❌ \(failed) 项失败")
        return failed == 0 ? 0 : 1
    }
}

#endif
