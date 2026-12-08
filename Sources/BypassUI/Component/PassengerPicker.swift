import SwiftUI
import BypassService
import BypassNet
import BypassDomain

/// 乘客勾选面板。
///
/// 原版把乘客列表放在左侧「抢票设置」里，勾选后创建的任务即带这些人。
/// 之前只写了 `app.passengers.filter(\.isSelected)` 的读取方，
/// 却没有任何地方能勾选，导致建任务永远提示「请先勾选乘客」。
struct PassengerPicker: View {
    @EnvironmentObject var app: AppState

    /// 侧栏窄版用 popover，宽版直接内嵌
    var compact: Bool = false

    @State private var showPopover = false

    private var selectedCount: Int {
        app.passengers.filter(\.isSelected).count
    }

    var body: some View {
        if compact {
            Button {
                showPopover.toggle()
            } label: {
                Image(systemName: "person.2")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selectedCount > 0 ? DS.Palette.accent : DS.Palette.tertiary)
                    .frame(width: 34, height: 30)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.s)
                        .fill(selectedCount > 0 ? DS.Palette.accent.opacity(0.10) : .clear))
            }
            .buttonStyle(.plain)
            .help("选择乘客")
            .popover(isPresented: $showPopover, arrowEdge: .trailing) {
                list
                    .frame(width: 220)
                    .padding(DS.Space.m)
            }
        } else {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                header
                if app.passengers.isEmpty {
                    Text(app.isLoggedIn ? "暂无乘客" : "登录后显示乘客")
                        .font(.system(size: 10))
                        .foregroundStyle(DS.Palette.tertiary)
                        .padding(.horizontal, DS.Space.m)
                } else {
                    list
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("乘客")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(DS.Palette.tertiary)
            if selectedCount > 0 {
                Text("\(selectedCount)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DS.Palette.accent)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(DS.Palette.accent.opacity(0.12)))
            }
            Spacer(minLength: 0)
            if !app.passengers.isEmpty {
                Button(selectedCount == app.passengers.count ? "清空" : "全选") {
                    let all = selectedCount == app.passengers.count
                    for i in app.passengers.indices {
                        app.passengers[i].isSelected = !all
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 9))
                .foregroundStyle(DS.Palette.tertiary)
            }
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.top, DS.Space.s)
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(app.passengers.enumerated()), id: \.element.id) { idx, p in
                    Button {
                        app.passengers[idx].isSelected.toggle()
                    } label: {
                        HStack(spacing: DS.Space.s) {
                            Image(systemName: p.isSelected
                                  ? "checkmark.square.fill" : "square")
                                .font(.system(size: 11))
                                .foregroundStyle(p.isSelected
                                                 ? DS.Palette.accent : DS.Palette.tertiary)
                            Text(p.name)
                                .font(.system(size: 11))
                                .foregroundStyle(DS.Palette.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(shortType(p.passengerTypeName))
                                .font(.system(size: 9))
                                .foregroundStyle(DS.Palette.tertiary)
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, DS.Space.xs)
        }
        .frame(maxHeight: 180)
    }

    /// 「成人」「学生」→ 「成」「学」，窄栏里省空间
    private func shortType(_ s: String) -> String {
        if s.contains("学") { return "学生" }
        if s.contains("儿童") { return "儿童" }
        if s.contains("残") { return "残军" }
        return "成人"
    }
}
