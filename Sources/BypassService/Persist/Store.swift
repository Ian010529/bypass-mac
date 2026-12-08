import Foundation
import BypassNet
import BypassDomain

/// 单条任务解码失败不影响其它任务。
/// 放在文件作用域，供 AppConfig 的容错解码使用。
private struct LossyGrabTask: Decodable {
    let value: GrabTask?
    init(from decoder: Decoder) throws {
        value = try? GrabTask(from: decoder)
    }
}

/// 持久化配置（对应原版"用户配置按文件夹区分、重启不丢"的语义）。
public struct AppConfig: Codable {
    public var proxy = ProxySetting()
    public var pollInterval: Double = 3
    public var autoStopOnHit = true
    /// 高速轮询（节流 250ms → 100ms）
    public var fastPolling = false
    public var leadSeconds: Double = 0
    public var lastFromTelecode: String?
    public var lastToTelecode: String?
    /// 上次登录的账号名。cookie 恢复登录态时用它显示真实用户名，
    /// 否则界面只能显示「已登录」，用户分不清是哪个账号。
    public var lastLoginUser: String?
    public var tasks: [GrabTask] = []
    public var version = 1

    public init() {}

    /// 容错解码：任何字段缺失都取默认值。
    /// 否则新增一个字段就会让旧 config.json 整体解不出，
    /// 用户的任务列表与设置被静默清空。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        proxy = c.tolerant(.proxy, ProxySetting())
        pollInterval = c.tolerant(.pollInterval, 3)
        autoStopOnHit = c.tolerant(.autoStopOnHit, true)
        fastPolling = c.tolerant(.fastPolling, false)
        leadSeconds = c.tolerant(.leadSeconds, 0)
        lastFromTelecode = c.tolerantOptional(.lastFromTelecode)
        lastToTelecode = c.tolerantOptional(.lastToTelecode)
        lastLoginUser = c.tolerantOptional(.lastLoginUser)
        // 单条任务解不出来时跳过该条，而不是整份配置作废
        let lossy = (try? c.decodeIfPresent([LossyGrabTask].self, forKey: .tasks)) ?? nil
        tasks = (lossy ?? []).compactMap(\.value)
        version = c.tolerant(.version, 1)
    }

    public init(pollInterval: Double = 3, leadSeconds: Double = 0, lastFromTelecode: String? = nil, lastToTelecode: String? = nil, lastLoginUser: String? = nil, tasks: [GrabTask] = []) {
        self.pollInterval = pollInterval
        self.leadSeconds = leadSeconds
        self.lastFromTelecode = lastFromTelecode
        self.lastToTelecode = lastToTelecode
        self.lastLoginUser = lastLoginUser
        self.tasks = tasks
    }}

/// 本地存储：配置 + 日志落盘。
///
/// 目录：~/Library/Application Support/BypassMac/
///   config.json          配置与任务列表
///   Logs/YYYY-MM-DD.log  按日切分的运行日志（对应原版 Logs 文件夹）
public final class Store {
    public static let shared: Store = {
        let s = Store()
        s.syncCookieDir()
        return s
    }()

    init() {}

    private let fm = FileManager.default

    /// 数据根目录。
    ///
    /// 默认 ~/Library/Application Support/BypassMac；
    /// 若设置了环境变量 BYPASS_DATA_DIR 则用它（便于便携部署与受限环境测试）。
    /// 把数据目录同步给传输层，避免它自己重复推导路径。
    private func syncCookieDir() {
        CookieStore.shared.storageDir = supportDir
    }

    public var supportDir: URL {
        if let custom = ProcessInfo.processInfo.environment["BYPASS_DATA_DIR"],
           !custom.isEmpty {
            let d = URL(fileURLWithPath: custom, isDirectory: true)
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
            return d
        }
        let d = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BypassMac", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    public var configURL: URL { supportDir.appendingPathComponent("config.json") }
    public var logsDir: URL {
        let d = supportDir.appendingPathComponent("Logs", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: 配置

    public func loadConfig() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL),
              let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return cfg
    }

    /// 最近一次保存失败的原因（供界面/诊断读取）
    public private(set) var lastSaveError: String?

    @discardableResult
    public func saveConfig(_ cfg: AppConfig) -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(cfg) else {
            lastSaveError = "编码失败"
            return false
        }
        do {
            // 原子写，避免崩溃时留下半个文件
            try data.write(to: configURL, options: .atomic)
            lastSaveError = nil
            return true
        } catch {
            lastSaveError = error.localizedDescription
            return false
        }
    }

    // MARK: 日志落盘

    private lazy var dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private lazy var timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    public func logFileURL(for date: Date = Date()) -> URL {
        logsDir.appendingPathComponent(dayFormatter.string(from: date) + ".log")
    }

    /// 追加一条日志到当天文件
    public func appendLog(_ e: LogEntry) {
        let line = "\(timeFormatter.string(from: e.time)) [\(e.level.rawValue.uppercased())] \(e.text)\n"
        let url = logFileURL(for: e.time)
        guard let data = line.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    /// 读取某天的日志（默认今天）
    public func readLog(for date: Date = Date()) -> String {
        (try? String(contentsOf: logFileURL(for: date), encoding: .utf8)) ?? ""
    }

    /// 已存在的日志日期（降序）
    public func logDates() -> [String] {
        let files = (try? fm.contentsOfDirectory(atPath: logsDir.path)) ?? []
        return files.filter { $0.hasSuffix(".log") }
            .map { String($0.dropLast(4)) }
            .sorted(by: >)
    }

    /// 日志总容量上限。
    ///
    /// 实测（20ms 轮询、每请求一条 NET 行）：**20.7 MB/小时、497 MB/天**。
    /// 只按天数清理（30 天）会累积到 14.6 GB——按天清理挡不住高频场景。
    /// 因此必须有总容量上限，超了就删最旧的。
    public static let logBudgetBytes: Int = 50 * 1024 * 1024

    /// 当前日志总字节数
    public var logTotalBytes: Int {
        logDates().reduce(0) { sum, name in
            let p = logsDir.appendingPathComponent(name + ".log").path
            let sz = (try? fm.attributesOfItem(atPath: p)[.size] as? Int) ?? 0
            return sum + (sz ?? 0)
        }
    }

    /// 清理日志。两条规则同时生效：
    ///   1. 超过 `keepDays` 天的删除
    ///   2. 总量超过 `logBudgetBytes` 时，从最旧的开始删到预算以内
    public func pruneLogs(keepDays: Int = 30) {
        // 规则 1：按天
        let cutoff = Calendar.current.date(byAdding: .day, value: -keepDays, to: Date()) ?? Date()
        for name in logDates() {
            guard let d = dayFormatter.date(from: name), d < cutoff else { continue }
            try? fm.removeItem(at: logsDir.appendingPathComponent(name + ".log"))
        }

        // 规则 2：按总容量（最旧优先）
        var total = logTotalBytes
        guard total > Self.logBudgetBytes else { return }
        // logDates() 是降序，反过来从最旧开始删
        for name in logDates().reversed() {
            if total <= Self.logBudgetBytes { break }
            let url = logsDir.appendingPathComponent(name + ".log")
            let sz = ((try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) ?? 0
            // 当天文件不删（正在写，删了会丢当前会话日志）
            if name == dayFormatter.string(from: Date()) { continue }
            try? fm.removeItem(at: url)
            total -= sz
        }
    }
}
