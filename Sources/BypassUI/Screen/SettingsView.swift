import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 设置：分组列表，极简排版。
/// 用「标签 + 控件」两列布局，不用 GroupBox 边框。
struct SettingsView: View {
    @EnvironmentObject var app: AppState

    @State private var proxyTestResult = ""
    @State private var soundFiles: [URL] = []
    @State private var soundNote: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xxl) {
                networkSection
                behaviorSection
                systemSection
                dataSection
                aboutSection
            }
            .padding(.horizontal, DS.Space.xl)
            .padding(.top, DS.Space.xl)
            .padding(.bottom, DS.Space.huge)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Palette.canvas)
        .onAppear { refreshSounds() }
        .task {
            notifyStatus = await Notifier.shared.currentStatus()
        }
    }

    // MARK: 网络

    private var networkSection: some View {
        section("网络", subtitle: "12306 访问异常时可配置代理") {
            row("代理类型") {
                Picker("", selection: $app.proxy.kind) {
                    ForEach(ProxySetting.Kind.allCases, id: \.self) { k in
                        Text(k.displayName).tag(k)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }

            if app.proxy.kind != .none {
                row("地址") {
                    HStack(spacing: DS.Space.s) {
                        SoftField(placeholder: "127.0.0.1", text: $app.proxy.host, width: 150)
                        Text(":").foregroundStyle(DS.Palette.tertiary)
                        TextField("", value: $app.proxy.port, format: .number)
                            .textFieldStyle(.plain)
                            .font(DS.Font.mono)
                            .multilineTextAlignment(.center)
                            .frame(width: 62, height: 28)
                            .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                                .fill(DS.Palette.card.opacity(0.55)))
                    }
                }

                row("认证") {
                    HStack(spacing: DS.Space.s) {
                        SoftField(placeholder: "用户名 (可选)", text: $app.proxy.user, width: 130)
                        SecureField("", text: $app.proxy.password)
                            .textFieldStyle(.plain)
                            .font(DS.Font.body)
                            .frame(width: 130, height: 28)
                            .padding(.horizontal, DS.Space.s)
                            .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                                .fill(DS.Palette.card.opacity(0.55)))
                    }
                }

                row("") {
                    Toggle("信任代理证书（抓包/自建代理需要）",
                           isOn: $app.proxy.trustProxyCert)
                        .toggleStyle(.checkbox)
                        .font(DS.Font.caption)
                }

                row("") {
                    HStack(spacing: DS.Space.m) {
                        Button {
                            testProxy()
                        } label: {
                            Text("测试连接")
                        }
                        .buttonStyle(QuietButtonStyle())

                        if !proxyTestResult.isEmpty {
                            Text(proxyTestResult)
                                .font(DS.Font.caption)
                                .foregroundStyle(proxyTestResult.hasPrefix("✅")
                                                 ? .green : .orange)
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: 行为

    private var behaviorSection: some View {
        section("提醒", subtitle: "抢到票时的提示方式") {
            row("提示音") {
                HStack(spacing: DS.Space.m) {
                    Text(soundFiles.isEmpty
                         ? "系统默认"
                         : "\(soundFiles.count) 个自定义音频")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.secondary)
                    Button {
                        pickSound()
                    } label: {
                        Text("选择文件")
                    }
                    .buttonStyle(QuietButtonStyle())
                    Button {
                        SoundPlayer.shared.alert()
                    } label: {
                        Text("试听")
                    }
                    .buttonStyle(QuietButtonStyle())
                    Spacer()
                }
            }

            if !soundNote.isEmpty {
                row("") {
                    Text(soundNote)
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.tertiary)
                }
            }

            row("系统通知") {
                HStack(spacing: DS.Space.s) {
                    Text(notifyStatus)
                        .font(DS.Font.caption)
                        .foregroundStyle(notifyStatus.contains("已允许")
                                         ? DS.Palette.secondary : Color.orange)
                    Spacer()
                    Button("请求权限") {
                        Notifier.shared.requestPermission()
                    }
                    .buttonStyle(QuietButtonStyle())
                    Button("系统设置") {
                        Notifier.shared.openSystemSettings()
                    }
                    .buttonStyle(QuietButtonStyle())
                    .help("权限被拒时代码无法自行恢复，需在系统设置里打开")
                }
            }
            if notifyStatus.contains("已拒绝") {
                row("") {
                    Text("通知被系统拒绝：抢到票只会有应用内横幅。"
                         + "点「系统设置」打开通知权限。")
                        .font(DS.Font.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @State private var notifyStatus = "查询中…"

    // MARK: 系统

    private var systemSection: some View {
        section("系统", subtitle: "时间校准与防休眠") {
            row("服务器时间") {
                HStack(spacing: DS.Space.m) {
                    Text(TimeSync.shared.description)
                        .font(DS.Font.mono)
                        .foregroundStyle(DS.Palette.secondary)
                    Button {
                        Task { await TimeSync.shared.sync(using: app.http) }
                    } label: {
                        Text("重新校准")
                    }
                    .buttonStyle(QuietButtonStyle())
                    Spacer()
                }
            }

            row("轮询节流") {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("高速模式（节流 250ms → 100ms）",
                           isOn: $app.fastPolling)
                        .toggleStyle(.checkbox)
                        .font(DS.Font.caption)
                    Text(app.fastPolling
                         ? "约 8 次/秒。比原版快一倍，风控风险更高"
                         : "约 4 次/秒，与原版 Bypass 抓包一致")
                        .font(.system(size: 10))
                        .foregroundStyle(DS.Palette.tertiary)
                }
            }

            row("防休眠") {
                Text(app.engine.running ? "抢票进行中，已阻止休眠" : "空闲")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.secondary)
            }
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        section("数据", subtitle: "配置与日志存放位置") {
            row("数据目录") {
                HStack(spacing: DS.Space.m) {
                    Text(Store.shared.supportDir.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(DS.Palette.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([Store.shared.supportDir])
                    } label: {
                        Text("在访达中显示")
                    }
                    .buttonStyle(QuietButtonStyle())
                    Spacer()
                }
            }

            row("诊断") {
                HStack(spacing: DS.Space.m) {
                    Button {
                        exportDiagnostics()
                    } label: {
                        Text("导出诊断包")
                    }
                    .buttonStyle(QuietButtonStyle())
                    if let e = Store.shared.lastSaveError {
                        Text(e).font(DS.Font.caption).foregroundStyle(.orange).lineLimit(1)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: 关于

    private var aboutSection: some View {
        section("关于", subtitle: nil) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("分流抢票 · Mac 原生版")
                    .font(DS.Font.bodyStrong)
                Text("按 Windows 版 Bypass 1.1.9.9 的功能行为用 Swift 重写")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.secondary)
                Text("仅供个人学习与自用；请遵守 12306 使用条款，勿用于代购、倒票等行为。")
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.tertiary)
            }

            Hairline()

            row("版本") {
                HStack(spacing: DS.Space.s) {
                    Text(AppState.versionText.isEmpty ? "—" : AppState.versionText)
                        .font(DS.Font.mono)
                        .foregroundStyle(DS.Palette.secondary)
                    Spacer()
                    Button("检查更新") {
                        AppState.onCheckUpdates?()
                    }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(AppState.onCheckUpdates == nil)
                    .help(AppState.onCheckUpdates == nil
                          ? "当前构建未启用自动更新"
                          : "从 GitHub 检查新版本")
                }
            }
        }
    }

    // MARK: 布局工具

    private func section<C: View>(_ title: String, subtitle: String?,
                                  @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Palette.primary)
                if let s = subtitle {
                    Text(s)
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.tertiary)
                }
            }
            VStack(alignment: .leading, spacing: DS.Space.s) {
                content()
            }
            .padding(.leading, 2)
        }
    }

    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.l) {
            if !label.isEmpty {
                Text(label)
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(width: 76, alignment: .leading)
            } else {
                Color.clear.frame(width: 76, height: 1)
            }
            content()
        }
    }

    private func testProxy() {
        proxyTestResult = "测试中…"
        let snapshot = app.proxy
        Task {
            let probe = HttpSession()
            probe.proxy = snapshot
            do {
                let r = try await probe.postForm(EP.createQR, ["appid": "otn"])
                if let img = r.str("image"), img.count > 100 {
                    await MainActor.run {
                        proxyTestResult = "✅ 代理可用（经代理拿到二维码）"
                        app.engine.log(.info, "代理测试通过 \(snapshot.host):\(snapshot.port)")
                    }
                } else {
                    await MainActor.run {
                        proxyTestResult = "⚠️ 代理可达，但返回异常：\(r.text.prefix(60))"
                    }
                }
            } catch {
                await MainActor.run {
                    proxyTestResult = "❌ 代理不可用：\(error.localizedDescription)"
                }
            }
        }
    }

    private func refreshSounds() {
        soundFiles = SoundPlayer.shared.customFiles
    }

    private func pickSound() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        // allowedFileTypes 自 macOS 12 起弃用，改用 UTType
panel.allowedContentTypes = SoundPlayer.contentTypes
        panel.message = "选择抢到票时播放的音频"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if SoundPlayer.shared.importSound(from: url) {
            soundNote = "已添加：\(url.lastPathComponent)"
        } else {
            soundNote = "添加失败：格式不支持或无权限"
        }
        refreshSounds()
    }

    private func exportDiagnostics() {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "BypassMac-diag-\(f.string(from: Date())).txt"
        let url = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name)

        var lines: [String] = []
        lines.append("BypassMac 诊断信息")
        lines.append("时间: \(Date())")
        lines.append("系统: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("数据目录: \(Store.shared.supportDir.path)")
        lines.append("登录状态: \(app.loginState)")
        lines.append("任务数: \(app.engine.tasks.count)")
        lines.append("服务器时间: \(TimeSync.shared.description)")
        lines.append("Cookie: \(app.http.cookieSummary)")
        lines.append("代理: \(app.proxy.kind.rawValue) active=\(app.proxy.isActive)")
        lines.append("")
        lines.append("=== 最近日志 ===")
        lines.append(app.engine.logs.suffix(200)
            .map { "\(f.string(from: $0.time)) [\($0.level.rawValue)] \($0.text)" }
            .joined(separator: "\n"))

        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            app.engine.log(.info, "诊断包已导出: \(name)")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            app.engine.log(.error, "诊断导出失败: \(error.localizedDescription)")
        }
    }
}
