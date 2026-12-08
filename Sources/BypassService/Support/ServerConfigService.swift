import Foundation
import BypassDomain
import BypassNet

/// 服务端配置的定期同步。
///
/// 12306 用 `/otn/login/conf` 下发当前生效的查询端点（queryUrl）。
/// 客户端若把端点写死，调图/迁移之后会突然查不到车次——
/// 表现形式是「搜索不返回任何东西」，很难第一时间联想到端点变了。
///
/// 策略：
///   · 启动时拉一次
///   · 之后每 `ttl`（默认 10 分钟）或累计 N 次查询后重拉
///   · queryUrl 变化时立刻通知调用方（TicketService 优先用它）
public final class ServerConfigService {

    public var logger: ((LogLevel, String, String?) -> Void)?

    private let http: HttpSession
    private let lock = NSLock()

    private var _current: ServerConfig?
    private var loading = false
    private var queryCount = 0
    private var lastFetch: Date?

    /// 配置有效期
    public var ttl: TimeInterval = 10 * 60
    /// 或者累计这么多次查询后强制刷新
    public var refreshEveryQueries: Int = 30

    public init(http: HttpSession) {
        self.http = http
    }

    public var current: ServerConfig? {
        lock.lock(); defer { lock.unlock() }
        return _current
    }

    /// 当前应使用的查询路径。返回 nil 时调用方用内置默认池。
    public var effectiveQueryPath: String? {
        guard let c = current, !c.queryUrl.isEmpty else { return nil }
        return c.queryPath
    }

    /// 记录一次查询，必要时在后台刷新配置
    public func noteQuery() {
        lock.lock()
        queryCount += 1
        let needRefresh = queryCount >= refreshEveryQueries
        if needRefresh { queryCount = 0 }
        lock.unlock()
        if needRefresh {
            Task { await refreshIfStale(force: true) }
        }
    }

    /// 缓存过期或强制时刷新
    public func refreshIfStale(force: Bool = false) async {
        if !force {
            // withLock 在 async 环境下是安全的（不会跨越 await 持锁）
            let (last, have) = lock.withLock { (lastFetch, _current != nil) }
            if have, let last, Date().timeIntervalSince(last) < ttl { return }
        }

        // 「检查并置位」必须是原子的，否则两个并发 refresh 会重复请求
        let alreadyLoading = lock.withLock {
            if loading { return true }
            loading = true
            return false
        }
        if alreadyLoading { return }
        defer { lock.withLock { loading = false } }

        await fetch()
    }

    private func fetch() async {
        do {
            let res = try await http.postForm(EP.loginConf, [:],
                                              referer: EP.base + "/otn/leftTicket/init")
            guard let d = res.obj("data") else {
                logger?(.warn, "服务端配置无 data", nil)
                return
            }
            func str(_ k: String) -> String { (d[k] as? String) ?? "" }
            func yes(_ k: String) -> Bool { str(k) == "Y" }

            var millis: Int64 = 0
            if let n = d["now"] as? Int64 {
                millis = n
            } else if let n = d["now"] as? Int {
                millis = Int64(n)
            } else if let n = d["now"] as? Double {
                millis = Int64(n)
            }

            let cfg = ServerConfig(
                queryUrl: str("queryUrl"),
                reservationQueryUrl: str("yy_ticket_query"),
                supportsUAMLogin: yes("is_uam_login"),
                supportsSweepLogin: yes("is_sweep_login"),
                requiresPassCode: yes("is_login_passCode"),
                waitlistTimeSwitch: yes("is_open_updateHBTime"),
                serverMillis: millis,
                serverTimeText: str("nowStr"),
                fetchedAt: Date())

            let old = lock.withLock { () -> ServerConfig? in
                let o = _current
                _current = cfg
                lastFetch = Date()
                return o
            }

            // 端点迁移是关键事件，必须显式记录
            if let old, old.queryUrl != cfg.queryUrl {
                logger?(.warn,
                    "查询端点已变更：\(old.queryUrl.isEmpty ? "默认" : old.queryUrl)"
                    + " → \(cfg.queryUrl)，已自动切换",
                    nil)
            } else {
                logger?(.info, "服务端配置：queryUrl=\(cfg.queryUrl)", nil)
            }
        } catch {
            logger?(.warn, "服务端配置获取失败: \(error.localizedDescription)", nil)
        }
    }
}
