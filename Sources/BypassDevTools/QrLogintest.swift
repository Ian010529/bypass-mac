import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 验证"扫码成功后"的完整链路（checkqr→2 → uamtk → uamauthclient → 已登录）。
/// 这段代码此前从未被执行过。用法: --qrtest
public enum QrLoginTest {
    public static func run() -> Int32 {
        nonisolated(unsafe) var code: Int32 = 1
        nonisolated(unsafe) var done = false

        Task.detached {
            code = await go()
            done = true
            CFRunLoopStop(CFRunLoopGetMain())
        }
        let deadline = Date().addingTimeInterval(60)
        while !done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return done ? code : 1
    }

    static func go() async -> Int32 {
        var failed = 0
        func check(_ ok: Bool, _ what: String, _ d: String = "") {
            print("  \(ok ? "✅" : "❌") \(what)\(d.isEmpty ? "" : "  — \(d)")")
            if !ok { failed += 1 }
        }

        let http = HttpSession()
        var failure = ""
        http.logger = { level, text, _ in
            if level == .error || level == .warn { failure += "[\(level.rawValue)] \(text)\n" }
        }
        let login = LoginService(http: http)
        login.logger = { _, text, _ in print("     · \(text)") }

        print("== 扫码登录完成链路 ==")

        // 让 mock 进入"扫码成功"模式
        _ = try? await http.postForm(EP.base + "/__qr_success", [:])

        do {
            _ = try await login.createQR()
            check(true, "生成二维码")

            var cont = true
            var rounds = 0
            while cont && rounds < 6 {
                rounds += 1
                cont = try await login.pollQR()
                print("     第 \(rounds) 轮: state=\(login.state) cont=\(cont)")
            }

            check(login.state != .waitingScan, "状态已离开 waitingScan", "\(login.state)")
            if case .loggedIn(let u) = login.state {
                check(true, "登录成功", u)
            } else {
                check(false, "登录成功", "最终状态 \(login.state)")
            }
            if !failure.isEmpty { print("     错误日志:\n\(failure)") }
        } catch {
            check(false, "流程抛错", error.localizedDescription)
            if !failure.isEmpty { print("     错误日志:\n\(failure)") }
        }
        return failed == 0 ? 0 : 1
    }
}

#endif
