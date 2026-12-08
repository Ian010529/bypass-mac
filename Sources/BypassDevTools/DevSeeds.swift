import Foundation
import BypassDomain
import BypassNet
import BypassService
import BypassUI

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 调试预置：命令行参数触发的示例数据与自动查询。
///
/// 全部集中在 DevTools，产品代码不含这些分支。
/// 通过 `DevSeeds.configure(from:)` 在启动最早期读参数置位，
/// 由 `applyIfNeeded()` 在首帧后统一执行。
public enum DevSeeds {

    public nonisolated(unsafe) static var seedTasks = false
    public nonisolated(unsafe) static var appearance: String?
    public nonisolated(unsafe) static var windowWidth: CGFloat?
    public nonisolated(unsafe) static var searchFrom: String?
    public nonisolated(unsafe) static var showResults: String?
    public nonisolated(unsafe) static var autoQuery = false
    public nonisolated(unsafe) static var pendingPage: String?
    public nonisolated(unsafe) static var notifyProbe = false
    public nonisolated(unsafe) static var notifyE2E = false
    public nonisolated(unsafe) static var successProbe = false
    public nonisolated(unsafe) static var flowProbe = false

    private nonisolated(unsafe) static var applied = false

    /// 解析命令行。在 main.swift 最早期调用一次。
    public static func configure(from args: [String]) {
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        seedTasks   = args.contains("--seedtask")
        autoQuery   = args.contains("--autoquery")
        appearance  = value("--appearance")
        searchFrom  = value("--search")
        showResults = value("--showresults")
        pendingPage = value("--page")
        notifyProbe = args.contains("--notifyprobe")
        notifyE2E = args.contains("--notifye2e")
        successProbe = args.contains("--successprobe")
        flowProbe = args.contains("--flowprobe")
        try? ("args=" + args.joined(separator: " ") + " notifyProbe=\(notifyProbe)")
            .write(toFile: "/tmp/bypass-args.txt", atomically: true, encoding: .utf8)
        if let w = value("--width"), let d = Double(w) { windowWidth = d }
        if args.contains("--skiplogin")
            || ProcessInfo.processInfo.environment["BYPASS_SKIP_LOGIN"] == "1" {
            DebugFlags.skipLogin = true
        }
    }

    /// 首帧后执行预置。幂等。
    @MainActor
    public static func applyIfNeeded() async {
        guard !applied else { return }
        applied = true
        try? "applied, notifyProbe=\(notifyProbe)\n".write(toFile: "/tmp/bypass-seeds.txt",
                atomically: true, encoding: .utf8)

        if flowProbe {
            await FlowProbe.run()
        }
        if successProbe {
            await SuccessProbe.run()
        }
        if notifyE2E {
            await NotifyE2E.run()
        }
        if notifyProbe {
            await NotifyProbe.run()
            if let out = ProcessInfo.processInfo.environment["BYPASS_PROBE_OUT"] {
                // 让外部能读到结果（stdout 在 GUI 进程里通常被丢弃）
                print("probe done -> \(out)")
            }
        }
        if seedTasks { await seedDemoTasks() }
        if autoQuery { await runAutoQuery() }
        if let kw = searchFrom {
            await AppEntry.loadStations()
            AppEntry.selection = "query"
            AppEntry.fromText = kw
        }
        // 预置查询要等登录完成，交给 UI 层在登录后执行
        if let spec = showResults {
            AppEntry.setPendingAutoQuery(spec)
        }
        if let p = pendingPage { AppEntry.selection = p }
    }

    @MainActor
    private static func seedDemoTasks() async {
        await AppEntry.loadStations()
        await AppDiagnostics.seedTask()
    }

    @MainActor
    private static func runAutoQuery() async {
        await AppEntry.loadStations()
        guard let f = AppEntry.station(named: "北京"),
              let t = AppEntry.station(named: "上海") else { return }
        var c = AppEntry.condition
        c.fromStation = f
        c.toStation = t
        c.date = Calendar.current.date(byAdding: .day, value: 6, to: Date()) ?? Date()
        AppEntry.condition = c
        AppEntry.fromText = f.name
        AppEntry.toText = t.name
        await AppEntry.query()
    }
}

/// 把「登录后执行预置查询」的意图转交给 UI 层。
/// 用一个显式的 relay 而不是全局静态散布，便于追踪。
public enum AutoQueryRelay {
    public nonisolated(unsafe) static var spec: String?
}

#endif
