import Foundation
import UniformTypeIdentifiers
import BypassNet
import BypassDomain
import AppKit
import AVFoundation
import IOKit.pwr_mgt
import UserNotifications

// MARK: - 提示音

/// 抢到票时的提醒音。支持三件事（对应原版 Music 文件夹的语义）：
///  1. 读取 App 同级 Music/ 目录里的自定义音频（mp3/wav/m4a/aiff）
///  2. 为空则用系统音
///  3. 可循环播放直到手动停止
public final class SoundPlayer {
    public static let shared = SoundPlayer()
    private var player: AVAudioPlayerPool?
    private var repeatsLeft = 0

    public static let extensions = ["mp3", "wav", "m4a", "aiff", "caf"]

    /// 与 extensions 对应的 UTType（NSOpenPanel 用；allowedFileTypes 已弃用）
    public static var contentTypes: [UTType] {
        extensions.compactMap { UTType(filenameExtension: $0) }
    }

    /// 用户自定义音频目录（可写）：数据目录下的 Music/
    public var userMusicDir: URL {
        let d = Store.shared.supportDir.appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// App 内置音频目录（只读，构建时拷入）
    private var bundledMusicDir: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Music", isDirectory: true)
    }

    /// 合并候选：用户目录优先，其次内置目录
    public var customFiles: [URL] {
        var out: [URL] = []
        for dir in [userMusicDir, bundledMusicDir].compactMap({ $0 }) {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil)) ?? []
            out += files.filter { Self.extensions.contains($0.pathExtension.lowercased()) }
        }
        return out
    }

    /// 把用户选择的音频复制进用户目录，返回是否成功
    @discardableResult
    public func importSound(from url: URL) -> Bool {
        guard Self.extensions.contains(url.pathExtension.lowercased()) else { return false }
        let dst = userMusicDir.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dst)
        do {
            try FileManager.default.copyItem(at: url, to: dst)
            return true
        } catch {
            return false
        }
    }

    public func removeSound(_ url: URL) {
        guard url.path.hasPrefix(userMusicDir.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func revealMusicDir() {
        NSWorkspace.shared.open(userMusicDir)
    }

    /// 播一次提醒（默认重复 3 次）
    public func alert(times: Int = 3) {
        if let f = customFiles.randomElement(), play(file: f, times: times) { return }
        // 退化为系统音
        for i in 0..<max(times, 1) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.9) {
                NSSound(named: "Glass")?.play()
            }
        }
    }

    @discardableResult
    private func play(file: URL, times: Int) -> Bool {
        guard let p = AVAudioPlayerPool(contentsOf: file) else { return false }
        player = p
        repeatsLeft = max(times, 1)
        p.onFinish = { [weak self] in
            guard let self else { return }
            self.repeatsLeft -= 1
            if self.repeatsLeft > 0 { p.play() } else { self.player = nil; p.stop() }
        }
        p.play()
        return true
    }

    public func stop() { player?.stop(); player = nil; repeatsLeft = 0 }
}

/// AVAudioPlayer 的极薄包装，避免在无音频设备时崩
private final class AVAudioPlayerPool {
    private let player: AVAudioPlayerProxy
    public var onFinish: (() -> Void)?

    public init?(contentsOf url: URL) {
        guard let p = AVAudioPlayerProxy(contentsOf: url) else { return nil }
        player = p
        p.owner = self
    }
    public func play() { player.play() }
    public func stop() { player.stop() }
    fileprivate func finished() { onFinish?() }
}

/// 直接桥到 AVFoundation，用 KVO 检测播放结束
private final class AVAudioPlayerProxy: NSObject, AVAudioPlayerDelegate {
    private var player: AnyObject?           // AVAudioPlayer
    weak var owner: AVAudioPlayerPool?
    private var observer: NSKeyValueObservation?

    public init?(contentsOf url: URL) {
        super.init()
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.delegate = self
        p.prepareToPlay()
        player = p
    }
    public func play() { (player as? AVAudioPlayer)?.play() }
    public func stop() { (player as? AVAudioPlayer)?.stop() }

    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        owner?.finished()
    }
}

// MARK: - 防休眠

/// 原版调用 SetThreadExecutionState 阻止系统睡眠；macOS 用 IOPMAssertion。
public final class SleepBlocker {
    public static let shared = SleepBlocker()
    private var assertionID: IOPMAssertionID = 0
    private(set) var isActive = false

    @discardableResult
    public func start(reason: String = "Bypass 正在抢票") -> Bool {
        guard !isActive else { return true }
        let type = kIOPMAssertionTypeNoIdleSleep as CFString
        let ok = IOPMAssertionCreateWithName(type,
                    IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    reason as CFString, &assertionID) == kIOReturnSuccess
        isActive = ok
        return ok
    }

    public func stop() {
        guard isActive else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isActive = false
    }
}

// MARK: - 通知

/// 系统通知。
///
/// 两个必须处理的坑（都是实测踩出来的）：
///
/// 1. **前台抑制**：macOS 默认在 App 处于前台时不显示横幅。抢票时用户
///    正盯着界面，所以「抢到了」的横幅根本不会出现。必须在
///    `UNUserNotificationCenterDelegate.willPresent` 里显式要求展示。
///
/// 2. **裸二进制崩溃**：直接运行 SwiftPM 的 .build/debug 可执行文件时，
///    `currentNotificationCenter` 会抛 NSInternalInconsistencyException
///    把进程打掉，所以要先判断是不是真的在 .app 里。
public final class Notifier: NSObject, UNUserNotificationCenterDelegate {

    public static let shared = Notifier()

    /// 上次授权结果，供界面显示
    public private(set) var authorized = false
    /// 诊断日志回调
    public var logger: ((LogLevel, String) -> Void)?

    /// 只有在真正的 .app bundle 里才可用
    public var available: Bool {
        Bundle.main.bundleIdentifier != nil
            && Bundle.main.bundleURL.pathExtension == "app"
    }

    /// 装 delegate。必须在任何通知投递之前调用一次。
    public func setup() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        logger?(.info, "通知中心已就绪")
    }

    public func requestPermission() {
        guard available else {
            logger?(.warn, "当前不是 .app 包，系统通知不可用")
            return
        }
        setup()
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]) { ok, err in
            self.authorized = ok
            if ok {
                self.logger?(.info, "通知已授权")
                return
            }
            // 已经在系统里授权过的情况下，request 仍可能返回错误
            // （adhoc 签名每次重打包都会变，系统据此重新评估）。
            // 这时不能直接报「授权失败」——要读实际状态再判断，
            // 否则日志会误导用户以为通知坏了。
            Task {
                let st = await self.currentStatus()
                let good = (st == "已允许" || st == "临时允许")
                self.authorized = good
                if good {
                    self.logger?(.info, "通知已允许（沿用系统既有授权）")
                } else {
                    let why = err?.localizedDescription ?? st
                    self.logger?(.warn, "通知不可用：\(why)")
                }
            }
        }
    }

    /// 直接跳到「系统设置 → 通知 → 本应用」。
    /// 权限被拒时，代码无法自行恢复，只能引导用户手动开启。
    public func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        // macOS 13+ 的统一设置深链
        let urls = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)",
            "x-apple.systempreferences:com.apple.preference.notifications"
        ]
        for u in urls {
            if let url = URL(string: u), NSWorkspace.shared.open(url) { return }
        }
    }

    /// 查询当前授权状态（用于设置页展示与诊断）
    public func currentStatus() async -> String {
        guard available else { return "不可用（未打包为 .app）" }
        let s = await UNUserNotificationCenter.current().notificationSettings()
        switch s.authorizationStatus {
        case .notDetermined: return "未申请"
        case .denied:        return "已拒绝"
        case .authorized:    return "已允许"
        case .provisional:   return "临时允许"
        case .ephemeral:     return "临时"
        @unknown default:    return "未知"
        }
    }

    /// 是否已经就「通知被拒」提醒过用户（避免每次抢票都刷一条日志）
    private var warnedDenied = false

    public func notify(title: String, body: String) {
        guard available else { return }
        if !warnedDenied {
            Task {
                let st = await self.currentStatus()
                if st == "已拒绝" {
                    self.warnedDenied = true
                    self.logger?(.warn,
                        "通知权限被拒，抢到票只会有应用内横幅。"
                        + "可在「设置 → 开启通知」里打开")
                }
            }
        }
        setup()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // 让通知在锁屏/通知中心里也能留下痕迹
        content.interruptionLevel = .timeSensitive
        let req = UNNotificationRequest(identifier: UUID().uuidString,
                                        content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { err in
            if let err {
                self.logger?(.warn, "通知投递失败: \(err.localizedDescription)")
            }
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    /// App 在前台时也要展示横幅——这是「抢到票没通知」的主因。
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

// MARK: - 服务器时间校准

/// 12306 的放票与余票刷新以服务端时间为准，本地时钟偏差会导致"总是慢半拍"。
/// 这里用 HTTP 响应的 Date 头估算偏移，并做多轮取中位数以抵抗抖动。
public final class TimeSync {
    public static let shared = TimeSync()

    public private(set) var offset: TimeInterval = 0        // server - local
    private(set) var lastSync: Date?
    private(set) var samples: [TimeInterval] = []

    /// 校准后的"现在"
    public func now() -> Date { Date().addingTimeInterval(offset) }

    public func sync(times: Int = 3, using http: HttpSession) async {
        var vals: [TimeInterval] = []
        for _ in 0..<times {
            if let off = await singleProbe(http: http) { vals.append(off) }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard !vals.isEmpty else { return }
        vals.sort()
        offset = vals[vals.count / 2]
        samples = vals
        lastSync = Date()
    }

    /// 用 HEAD 请求 12306 首页，比对 Date 头与本地时间
    private func singleProbe(http: HttpSession) async -> TimeInterval? {
        let t0 = Date()
        do {
            // 用站内可达的静态资源做探测：根路径 "/" 对 12306 会 302 到门户，
            // 既拿不到 Date 头也有被计入风控的风险。
            let res = try await http.head(EP.stationJS)
            let t1 = Date()
            guard let dateStr = res.headers["Date"] else { return nil }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "GMT")
            f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
            guard let server = f.date(from: dateStr) else { return nil }
            let rtt = t1.timeIntervalSince(t0)
            // 假设网络单程对称，服务端时间对应本地的中点
            let localAtServer = t0.addingTimeInterval(rtt / 2)
            return server.timeIntervalSince(localAtMidpoint(localAtServer))
        } catch {
            return nil
        }
    }

    private func localAtMidpoint(_ d: Date) -> Date { d }

    public var description: String {
        if lastSync == nil { return "未校准" }
        return String(format: "偏移 %+.0f ms", offset * 1000)
    }
}
