import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 验证 HttpSession 的代理配置真正生效。
/// 用法: ./BypassMac --proxytest <host> <port>
public enum ProxyTest {
    public static func run() -> Int32 {
        let args = CommandLine.arguments
        guard args.count >= 4, let port = Int(args[3]) else {
            print("用法: --proxytest <host> <port>")
            return 1
        }
        let host = args[2]
        nonisolated(unsafe) var code: Int32 = 1
        nonisolated(unsafe) var done = false

        Task.detached {
            let http = HttpSession()
            var px = ProxySetting()
            px.kind = .http
            px.host = host
            px.port = port
            if args.count >= 5 && args[4] == "--trust" { px.trustProxyCert = true }
            http.proxy = px

            print("== 代理验证 \(host):\(port) ==")
            print("   isActive=\(px.isActive) trustProxyCert=\(px.trustProxyCert)")

            do {
                let r = try await http.postForm(EP.createQR, ["appid": "otn"])
                print("   二维码: status=\(r.statusCode) size=\(r.data.count)")
                if let img = r.str("image"), img.count > 100 {
                    print("   ✅ 经代理拿到了二维码（\(img.count) 字符）")
                    code = 0
                } else {
                    print("   ❌ 返回不含 image: \(r.text.prefix(120))")
                }
            } catch {
                print("   ❌ 请求失败: \(error.localizedDescription)")
            }
            done = true
            CFRunLoopStop(CFRunLoopGetMain())
        }

        let deadline = Date().addingTimeInterval(40)
        while !done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return code
    }
}

#endif
