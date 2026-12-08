// swift-tools-version:5.9
import PackageDescription

/// 模块分层（依赖只能向下，不能反向）：
///
///   BypassMac      ← 可执行入口，只做启动与参数解析
///     ↑
///   BypassUI       ← SwiftUI 视图 + 视图模型
///     ↑
///   BypassService  ← 业务逻辑（登录/查询/下单/候补/抢票引擎/持久化）
///     ↑
///   BypassNet      ← HTTP 传输（会话、cookie、限流）
///     ↑
///   BypassDomain   ← 纯领域模型与值对象，零依赖
///
/// BypassDevTools 虽然出现在 BypassMac 的 dependencies 里（SwiftPM 不支持
/// 按构建配置条件依赖），但**所有文件都包在 #if DEBUG 内**，
/// release 构建时该模块为空，诊断代码不会进入产品二进制。
/// 用 Scripts/verify_release.sh 自动验证这一点。
let package = Package(
    name: "BypassMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "BypassMac", targets: ["BypassMac"]),
        .executable(name: "bypass-devtools", targets: ["DevToolsCLI"]),
    ],
    dependencies: [
        // 自动更新。Sparkle 2 用 EdDSA(ed25519) 签名校验更新包，
        // 该签名与 Apple 代码签名相互独立，因此 adhoc 签名下也能工作。
        // 注意：仅当启用 hardened runtime + library validation 时，
        // adhoc 签名的 app 才可能无法加载 Sparkle；本项目未启用。
        .package(url: "https://github.com/sparkle-project/Sparkle",
                 from: "2.6.0"),
    ],
    targets: [
        // 1. 纯模型：不 import 任何业务/网络/UI
        .target(
            name: "BypassDomain",
            path: "Sources/BypassDomain"
        ),

        // 2. 传输层：只管发请求与维护会话
        .target(
            name: "BypassNet",
            dependencies: ["BypassDomain"],
            path: "Sources/BypassNet"
        ),

        // 3. 业务层：所有 12306 语义都在这里
        .target(
            name: "BypassService",
            dependencies: ["BypassDomain", "BypassNet"],
            path: "Sources/BypassService"
        ),

        // 4. 界面层：视图 + 视图模型
        .target(
            name: "BypassUI",
            dependencies: ["BypassDomain", "BypassNet", "BypassService"],
            path: "Sources/BypassUI"
        ),

        // 5. 入口：极薄，只负责把上面几层装起来
        .executableTarget(
            name: "BypassMac",
            dependencies: [
                "BypassDomain", "BypassNet", "BypassService", "BypassUI", "BypassDevTools",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/BypassMac"
        ),

        // 6. 诊断工具库：仅被入口在带调试参数时调用
        .target(
            name: "BypassDevTools",
            dependencies: ["BypassDomain", "BypassNet", "BypassService", "BypassUI"],
            path: "Sources/BypassDevTools"
        ),

        // 独立的诊断命令行，不参与产品构建
        .executableTarget(
            name: "DevToolsCLI",
            dependencies: ["BypassDevTools"],
            path: "Sources/DevToolsCLI"
        ),
    ]
)
