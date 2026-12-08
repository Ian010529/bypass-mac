import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 登录门：未登录时占满整个窗口，登录成功后才进入主界面。
///
/// 设计延续欧美极简风格：大量留白、单一强调色、不用边框堆砌。
/// 左侧是品牌与说明，右侧是扫码区，窗口窄时自动堆叠。
struct LoginGateView: View {
    @EnvironmentObject var app: AppState
    @State private var appear = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 720

            HStack(spacing: 0) {
                if wide { brandSide.frame(maxWidth: .infinity) }
                if wide { Hairline().frame(width: 1).frame(maxHeight: .infinity) }
                loginSide(wide: wide)
                    .frame(width: wide ? 380 : nil)
                    .frame(maxWidth: wide ? 380 : .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DS.Palette.canvas)
        .onAppear {
            withAnimation(DS.Motion.standard) { appear = true }
            // 首次进入自动出码。
            //
            // 必须等 bootstrap 跑完：启动瞬间 loginState 还是初始的
            // .loggedOut，此时若立刻出码，明明 cookie 有效也会白生成
            // 一张二维码，并连带触发轮询与重复拉乘客。
            if app.bootReady, case .loggedOut = app.loginState {
                Task { await app.startLogin() }
            }
        }
        .onChange(of: app.bootReady) { ready in
            guard ready, case .loggedOut = app.loginState else { return }
            Task { await app.startLogin() }
        }
    }

    // MARK: 品牌侧

    private var brandSide: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()

            HStack(spacing: DS.Space.m) {
                Image(systemName: "tram.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(DS.Palette.accent)
                Text("Bypass")
                    .font(.system(size: 20, weight: .semibold))
            }
            .padding(.bottom, DS.Space.xxl)

            Text("抢票，\n快一步。")
                .font(.system(size: 34, weight: .semibold))
                .lineSpacing(4)
                .padding(.bottom, DS.Space.l)

            Text("登录后即可查询余票、创建抢票任务，\n命中时自动提交订单与候补。")
                .font(.system(size: 13))
                .foregroundStyle(DS.Palette.secondary)
                .lineSpacing(3)

            Spacer()

            HStack(spacing: DS.Space.l) {
                feature("bolt.fill", "毫秒级轮询")
                feature("checkmark.shield", "本机运行")
                feature("person.crop.circle.badge.clock", "自动候补")
            }
            .padding(.bottom, DS.Space.xl)
        }
        .padding(.horizontal, DS.Space.huge)
        .padding(.vertical, DS.Space.xxl)
        .opacity(appear ? 1 : 0)
        .offset(y: appear ? 0 : 12)
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 10))
        }
        .foregroundStyle(DS.Palette.tertiary)
    }

    // MARK: 登录侧

    private func loginSide(wide: Bool) -> some View {
        VStack(spacing: DS.Space.l) {
            Spacer()

            Text("登录 12306")
                .font(.system(size: 17, weight: .semibold))

            Text("打开 12306 App 扫一扫")
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.tertiary)

            qrPane
                .padding(.top, DS.Space.xs)

            Spacer()

            Text("凭据仅保存在本机，不会上传到第三方")
                .font(.system(size: 10))
                .foregroundStyle(DS.Palette.tertiary)
                .padding(.bottom, DS.Space.l)
        }
        .padding(.horizontal, DS.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(appear ? 1 : 0)
    }

    private var qrPane: some View {
        VStack(spacing: DS.Space.m) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.l)
                    .fill(Color.white)
                    .frame(width: 188, height: 188)
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.l)
                        .strokeBorder(DS.Palette.hairline))

                if let img = app.qrImage {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: 168, height: 168)
                } else {
                    VStack(spacing: DS.Space.s) {
                        ProgressView().controlSize(.small)
                        Text("正在获取二维码…")
                            .font(.system(size: 10))
                            .foregroundStyle(DS.Palette.tertiary)
                    }
                }
            }

            // 状态
            HStack(spacing: DS.Space.xs) {
                StatusDot(kind: dotKind)
                Text(hint)
                    .font(DS.Font.caption)
                    .foregroundStyle(isError ? .orange : DS.Palette.secondary)
            }
            .frame(height: 18)

            Button {
                Task { await app.startLogin() }
            } label: {
                Label("刷新二维码", systemImage: "arrow.clockwise")
            }
            .buttonStyle(QuietButtonStyle())
        }
    }

    private var dotKind: StatusDot.Kind {
        switch app.loginState {
        case .scanned: return .warning
        case .failed:  return .error
        default:       return .idle
        }
    }

    private var isError: Bool {
        if case .failed = app.loginState { return true }
        return false
    }

    private var hint: String {
        switch app.loginState {
        case .scanned:           return "已扫码，请在手机上确认"
        case .failed(let m):     return m
        case .loggedIn:          return "登录成功"
        default:                 return "等待扫码"
        }
    }
}
