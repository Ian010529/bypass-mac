#if DEBUG
import Foundation
import BypassDevTools

// 独立诊断入口。产品 App 不链接它，避免调试代码进产物。
let args = CommandLine.arguments
func has(_ f: String) -> Bool { args.contains(f) }
func arg(_ f: String, _ i: Int = 1) -> String? {
    guard let k = args.firstIndex(of: f), k + i < args.count else { return nil }
    return args[k + i]
}

switch true {
case has("--uiquery"):
    exit(UiQueryProbe.run(arg("--uiquery", 1) ?? "汕尾", arg("--uiquery", 2) ?? "广州南"))
case has("--loggrowth"):
    exit(LogGrowthProbe.run(arg("--loggrowth", 1).flatMap(Double.init) ?? 20))
case has("--multipax"):
    exit(MultiPaxProbe.run())
case has("--orders"):
    exit(OrdersProbe.run())
case has("--conf"):
    exit(ConfProbe.run())
case has("--account"):
    exit(AccountProbe.run())
case has("--saletime"):
    exit(SaleTimeProbe.run())
case has("--fromaudit"):
    exit(FromAudit.run(arg("--fromaudit", 1) ?? "北京", arg("--fromaudit", 2) ?? "上海"))
case has("--test"):
    exit(OfflineTests.run())
case has("--e2e"):
    exit(E2E.run())
case has("--selftest"):
    exit(QueryTest.run())
case has("--bench"):
    exit(Bench.run())
case has("--notifyprobe"):
    var done = false
    Task { await NotifyProbe.run(); done = true }
    while !done { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    exit(0)
case has("--enginerate"):
    // 引擎是 MainActor 隔离的：用 RunLoop 驱动主线程，全程 async 不阻塞
    var finished = false
    Task { @MainActor in
        await EngineRateProbe.run([0.02, 0.05, 0.1, 0.5])
        finished = true
    }
    while !finished {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    exit(0)
case has("--intervalaudit"):
    exit(IntervalAudit.run([(0.02, true), (0.05, true), (0.1, true),
                            (0.25, false), (0.5, false), (1.0, false)]))
case has("--schedtest"):
    exit(Bench.sched())
default:
    print("""
    bypass-devtools 诊断命令：
      --test                    离线断言
      --e2e                     端到端（需要 mock）
      --selftest                真实链路自检
      --bench <from> <to> <d>   查询基准
      --schedtest               定时精度
    """)
    exit(0)
}

#else

// release 构建不包含任何诊断命令。
// 保留一个可编译的空入口，避免 SwiftPM 报 "no main"。
import Foundation
FileHandle.standardError.write(Data("bypass-devtools 仅在 debug 构建可用\n".utf8))
exit(1)

#endif
