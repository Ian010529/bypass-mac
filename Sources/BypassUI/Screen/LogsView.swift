import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 运行日志：等宽、低对比，像终端但不是终端。
struct LogsView: View {
    @EnvironmentObject var app: AppState
    @State private var filter: LogLevel? = nil
    @State private var autoScroll = true

    private var shown: [LogEntry] {
        guard let f = filter else { return app.engine.logs }
        return app.engine.logs.filter { $0.level == f }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            if shown.isEmpty {
                EmptyState(icon: "text.alignleft",
                           title: "暂无日志",
                           hint: "操作过程中会在这里记录每一步网络请求与结果")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(shown) { e in
                                line(e).id(e.id)
                            }
                        }
                        .padding(.horizontal, DS.Space.l)
                        .padding(.vertical, DS.Space.s)
                    }
                    .onChange(of: shown.count) { _ in
                        if autoScroll, let last = shown.last {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .background(DS.Palette.canvas)
    }

    private var header: some View {
        HStack(spacing: DS.Space.m) {
            Text("\(shown.count) 条")
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.secondary)

            HStack(spacing: DS.Space.xs) {
                ForEach([nil, LogLevel.info, .warn, .error] as [LogLevel?], id: \.self) { lv in
                    Button(lv?.rawValue.uppercased() ?? "全部") {
                        filter = lv
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(filter == lv
                              ? DS.Palette.primary.opacity(0.07)
                              : .clear))
                    .foregroundStyle(filter == lv
                                     ? DS.Palette.primary
                                     : DS.Palette.tertiary)
                }
            }

            Spacer()

            Toggle("跟随", isOn: $autoScroll)
                .toggleStyle(.checkbox)
                .font(DS.Font.caption)

            Button {
                app.engine.logs.removeAll()
            } label: {
                Text("清空")
            }
            .buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(height: 44)
    }

    private func line(_ e: LogEntry) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Text(Self.time.string(from: e.time))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(DS.Palette.tertiary.opacity(0.7))
            Text(e.level.rawValue.uppercased())
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(color(e.level))
                .frame(width: 40, alignment: .leading)
            Text(e.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(e.level == .error ? color(.error) : DS.Palette.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
    }

    private func color(_ l: LogLevel) -> Color {
        switch l {
        case .error: return .red.opacity(0.8)
        case .warn:  return .orange.opacity(0.8)
        case .info:  return DS.Palette.tertiary
        case .net:   return DS.Palette.tertiary.opacity(0.7)
        }
    }

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()
}
