import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 设计系统。
///
/// 取向：欧美工具类应用（Linear / Things / Arc）的视觉语言
///   · 大量留白，元素之间用**空间**分隔，而不是线和框
///   · 层级靠**字号 + 字重 + 明度**，不靠颜色和边框
///   · 只用一种强调色，其余全是灰阶
///   · 圆角克制（6-10pt），阴影极轻
///
/// 深浅色：所有颜色都通过 `Color(nsColor:)` 语义色取值，系统会自动适配。
/// 自定义透明度（hairline、hover 底色）在深色下需要更强的对比才可见，
/// 因此统一走 `mix(_:)` 按当前外观放大。
enum DS {

    // MARK: 间距（4pt 基准）

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
        static let huge: CGFloat = 48
    }

    // MARK: 字号

    enum Font {
        static let title = SwiftUI.Font.system(size: 22, weight: .semibold)
        static let heading = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 13, weight: .regular)
        static let bodyStrong = SwiftUI.Font.system(size: 13, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 11, weight: .regular)
        static let label = SwiftUI.Font.system(size: 11, weight: .medium)
        static let mono = SwiftUI.Font.system(size: 13, weight: .regular, design: .monospaced)
        static let monoStrong = SwiftUI.Font.system(size: 15, weight: .semibold, design: .monospaced)
        static let monoLarge = SwiftUI.Font.system(size: 19, weight: .semibold, design: .monospaced)
    }

    // MARK: 圆角

    enum Radius {
        static let s: CGFloat = 6
        static let m: CGFloat = 10
        static let l: CGFloat = 14
    }

    // MARK: 动效

    enum Motion {
        /// 状态切换（导航、展开）
        static let standard = Animation.spring(response: 0.28, dampingFraction: 0.86)
        /// 轻量反馈（hover、高亮）
        static let quick = Animation.easeOut(duration: 0.12)
        /// 弹出层
        static let pop = Animation.spring(response: 0.32, dampingFraction: 0.82)
    }

    // MARK: 语义色

    enum Palette {
        static var canvas: Color { Color(nsColor: .textBackgroundColor) }
        static var surface: Color { Color(nsColor: .windowBackgroundColor) }
        static var card: Color { Color(nsColor: .controlBackgroundColor) }
        static var primary: Color { .primary }
        static var secondary: Color { .secondary }
        static var tertiary: Color { Color.secondary.opacity(0.62) }
        static var accent: Color { Color.accentColor }

        /// 分隔线：深色下需要更亮才可见
        static var hairline: Color {
            Color.primary.opacity(DS.isDark ? 0.12 : 0.07)
        }

        /// 悬停底色
        static var hover: Color {
            Color.primary.opacity(DS.isDark ? 0.05 : 0.03)
        }

        /// 选中底色
        static var selection: Color {
            Color.primary.opacity(DS.isDark ? 0.12 : 0.06)
        }

        /// 弱填充（按钮、徽标底）
        static func fill(_ strength: Double = 1.0) -> Color {
            Color.primary.opacity((DS.isDark ? 0.10 : 0.055) * strength)
        }

        /// 浮层底色：**保证不透明**。
        ///
        /// 之前弹层用 `controlBackgroundColor`、提示条用 `.regularMaterial`，
        /// 在 SwiftUI 里都会透出下层正文，影响阅读。
        ///
        /// 这里用固定 sRGB。注意不要用 `NSColor(name:dynamicProvider:)`——
        /// 它在 `.fill()` 里可能拿到未解析的动态色，等于透明。
        /// 深浅色靠 DS.isDark 分支，由根视图注入。
        static var popover: Color {
            isDark
                ? Color(.sRGB, red: 0.145, green: 0.145, blue: 0.153, opacity: 1)
                : Color(.sRGB, red: 1.000, green: 1.000, blue: 1.000, opacity: 1)
        }

        /// 浮层内部次级区域（分隔用的浅底）
        static var popoverInset: Color {
            isDark
                ? Color(.sRGB, red: 0.185, green: 0.185, blue: 0.196, opacity: 1)
                : Color(.sRGB, red: 0.965, green: 0.965, blue: 0.972, opacity: 1)
        }

        /// 浮层描边（在纯色底上提供边界感，替代阴影依赖）
        static var popoverBorder: Color {
            Color.primary.opacity(DS.isDark ? 0.16 : 0.10)
        }
    }

    /// 当前是否深色外观（由根视图注入，供无法读 environment 的静态位置使用）
    nonisolated(unsafe) static var isDark = false
}

// MARK: - 通用组件

/// 极细分隔线
struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(DS.Palette.hairline)
            .frame(height: DS.isDark ? 1 : 0.8)
    }
}

/// 竖向极细分隔线
struct VHairline: View {
    var height: CGFloat = 16
    var body: some View {
        Rectangle()
            .fill(DS.Palette.hairline)
            .frame(width: DS.isDark ? 1 : 0.8, height: height)
    }
}

/// 安静的文字标签
struct QuietLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(DS.Font.label)
            .foregroundStyle(DS.Palette.tertiary)
    }
}

/// 状态点
struct StatusDot: View {
    enum Kind { case idle, active, success, warning, error }
    let kind: Kind

    private var color: Color {
        switch kind {
        case .idle:    return Color.secondary.opacity(0.35)
        case .active:  return DS.Palette.accent
        case .success: return Color.green
        case .warning: return Color.orange
        case .error:   return Color.red
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
    }
}

/// 极简输入框
struct SoftField: View {
    let placeholder: String
    @Binding var text: String
    var width: CGFloat? = nil
    var mono = false
    var align: TextAlignment = .leading
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(mono ? DS.Font.mono : DS.Font.body)
            .multilineTextAlignment(align)
            .padding(.horizontal, DS.Space.s)
            .frame(width: width, height: 28)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.s)
                    .fill(DS.Palette.fill(focused ? 1.4 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.s)
                    .strokeBorder(focused ? DS.Palette.accent.opacity(0.55) : .clear,
                                  lineWidth: 1)
            )
            .focused($focused)
    }
}

/// 低调的工具栏按钮
struct QuietButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DS.Font.bodyStrong)
            .padding(.horizontal, prominent ? DS.Space.l : DS.Space.m)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.s)
                    .fill(prominent
                          ? DS.Palette.accent.opacity(configuration.isPressed ? 0.75 : 1)
                          : DS.Palette.fill(configuration.isPressed ? 1.8 : 1))
            )
            .foregroundStyle(prominent ? Color.white : DS.Palette.primary)
            .contentShape(Rectangle())
            .animation(DS.Motion.quick, value: configuration.isPressed)
    }
}

/// 空状态
struct EmptyState: View {
    let icon: String
    let title: String
    var hint: String? = nil
    var action: (() -> Void)? = nil
    var actionTitle: String = ""

    var body: some View {
        VStack(spacing: DS.Space.l) {
            Image(systemName: icon)
                .font(.system(size: 32, weight: .ultraLight))
                .foregroundStyle(DS.Palette.tertiary)

            VStack(spacing: DS.Space.xs) {
                Text(title)
                    .font(DS.Font.heading)
                    .foregroundStyle(DS.Palette.secondary)
                if let h = hint {
                    Text(h)
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Palette.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }
            }

            if let a = action, !actionTitle.isEmpty {
                Button(actionTitle, action: a)
                    .buttonStyle(QuietButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(DS.Space.huge)
        .offset(y: -30)
    }
}

/// 响应式断点
enum Breakpoint {
    /// 侧栏收成图标条
    static let sidebarCompact: CGFloat = 900
    /// 结果行隐藏站名、减少席别
    static let rowNarrow: CGFloat = 1080
    /// 结果行隐藏操作文字
    static let rowMinimal: CGFloat = 900
}
