import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 主框架。
///
/// 视觉取向：欧美工具类应用（Linear / Things）
///   · 侧栏只有图标+文字，无底色块，选中用极淡背景
///   · 顶部只有一条极简状态行，其余全部隐入内容区
///   · 大面积留白，分隔线极淡
///   · 窄窗口自动收起侧栏文字，仅留图标
struct ContentView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var hoveredNav: AppState.NavItem?

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 900
            HStack(spacing: 0) {
                sidebar(compact: compact)
                    .frame(width: compact ? 52 : 168)
                Hairline().frame(width: 1).frame(maxHeight: .infinity)
                    .overlay(Rectangle().fill(DS.Palette.hairline).frame(width: 1))
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(DS.Palette.canvas)
        .frame(minWidth: 760, minHeight: 560)
        .onAppear { DS.isDark = scheme == .dark }
        .onChange(of: scheme) { DS.isDark = $0 == .dark }
        .overlay(alignment: .top) {
            if let t = app.toast {
                ToastBar(text: t)
                    .zIndex(100)
            }
        }
        .overlay {
            if app.showSuccessBanner, let info = app.lastSuccess {
                SuccessOverlay(
                    info: info,
                    onClose: { app.showSuccessBanner = false },
                    onViewOrders: {
                        app.showSuccessBanner = false
                        app.selection = .orders
                        Task { await app.loadOrders() }
                    })
                    .zIndex(90)
            }
        }
    }

    // MARK: 侧栏

    private func sidebar(compact: Bool) -> some View {
        VStack(alignment: compact ? .center : .leading, spacing: 0) {
            // 应用标识
            HStack(spacing: DS.Space.s) {
                Image(systemName: "tram.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DS.Palette.accent)
                if !compact {
                    Text("Bypass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Palette.primary)
                }
            }
            .padding(.horizontal, compact ? 0 : DS.Space.l)
            .padding(.top, DS.Space.l)
            .padding(.bottom, DS.Space.xl)

            VStack(spacing: 2) {
                ForEach(AppState.NavItem.allCases) { item in
                    navButton(item, compact: compact)
                }
            }
            .padding(.horizontal, compact ? 6 : DS.Space.s)

            // 乘客勾选：登录后才有意义，放在导航下方、账号信息上方
            if app.isLoggedIn {
                if compact {
                    PassengerPicker(compact: true)
                        .padding(.top, DS.Space.s)
                } else {
                    Hairline()
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.s)
                    PassengerPicker(compact: false)
                }
            }

            Spacer(minLength: DS.Space.l)

            // 底部：仅登录状态指示 + 退出
            VStack(spacing: DS.Space.s) {
                Hairline()
                    .padding(.bottom, DS.Space.xs)
                if compact {
                    StatusDot(kind: app.isLoggedIn ? .success : .idle)
                        .padding(.vertical, DS.Space.s)
                } else {
                    HStack(spacing: DS.Space.s) {
                        StatusDot(kind: app.isLoggedIn ? .success : .idle)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(app.isLoggedIn ? app.loginUser : "未登录")
                                .font(DS.Font.caption)
                                .foregroundStyle(DS.Palette.secondary)
                                .lineLimit(1)
                            // 12306 下发的问候语（如「先生,下午好！」），
                            // 比冷冰冰的账号名更接近原站观感。
                            if app.isLoggedIn, let regards = app.account?.regard,
                               !regards.isEmpty {
                                Text(regards)
                                    .font(.system(size: 9))
                                    .foregroundStyle(DS.Palette.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if app.isLoggedIn {
                            Menu {
                                Button("退出登录", role: .destructive) {
                                    Task { await app.logout() }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(DS.Palette.tertiary)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .frame(width: 18)
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.bottom, DS.Space.m)
                }
            }
        }
    }

    private func navButton(_ item: AppState.NavItem, compact: Bool) -> some View {
        let selected = app.selection == item
        let hover = hoveredNav == item
        return Button {
            withAnimation(DS.Motion.standard) { app.selection = item }
        } label: {
            HStack(spacing: DS.Space.m) {
                Image(systemName: item.icon)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 18)
                if !compact {
                    Text(item.rawValue)
                        .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    Spacer(minLength: 0)
                    badge(item)
                }
            }
            .padding(.horizontal, compact ? 0 : DS.Space.m)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.s)
                    .fill(selected
                          ? DS.Palette.primary.opacity(0.06)
                          : (hover ? DS.Palette.primary.opacity(0.03) : .clear))
            )
            .foregroundStyle(selected ? DS.Palette.primary : DS.Palette.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredNav = hovering ? item : (hoveredNav == item ? nil : hoveredNav)
        }
        .help(compact ? item.rawValue : "")
    }

    @ViewBuilder
    private func badge(_ item: AppState.NavItem) -> some View {
        if item == .tasks, app.engine.running {
            StatusDot(kind: .warning)
        } else if item == .orders, !app.pendingOrders.isEmpty {
            Text("\(app.pendingOrders.count)")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.orange))
        }
    }

    // MARK: 内容

    @ViewBuilder
    private var detail: some View {
        switch app.selection {
        case .query:    QueryView()
        case .tasks:    TasksView(engine: app.engine)
        case .orders:   OrdersView()
        case .logs:     LogsView()
        case .settings: SettingsView()
        }
    }
}
