import SwiftUI
import AppKit
import BypassService
import BypassNet
import BypassDomain

/// 我的订单：待支付 + 历史，极简列表。
struct OrdersView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            if app.ordersLoading {
                loading
            } else if app.pendingOrders.isEmpty && app.orders.isEmpty
                      && app.waitlistOrders.isEmpty {
                EmptyState(
                    icon: "ticket",
                    title: "暂无订单",
                    hint: app.ordersError ?? "登录后可查看 12306 账号下的订单",
                    action: { Task { await app.loadOrders() } },
                    actionTitle: "刷新"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if !app.pendingOrders.isEmpty {
                            section("待支付", color: .orange)
                            ForEach(app.pendingOrders) { o in
                                row(o)
                                Hairline().padding(.horizontal, DS.Space.xl)
                            }
                        }
                        if !app.waitlistOrders.isEmpty {
                            section("候补中", color: .purple)
                            ForEach(app.waitlistOrders) { w in
                                waitlistRow(w)
                                if w.id != app.waitlistOrders.last?.id {
                                    Hairline().padding(.horizontal, DS.Space.xl)
                                }
                            }
                        }
                        if !app.orders.isEmpty {
                            section("历史订单", color: DS.Palette.tertiary)
                            ForEach(app.orders) { o in
                                row(o)
                                if o.id != app.orders.last?.id {
                                    Hairline().padding(.horizontal, DS.Space.xl)
                                }
                            }
                        }
                    }
                    .padding(.bottom, DS.Space.xl)
                }
            }
        }
        .background(DS.Palette.canvas)
        .task {
            if app.orders.isEmpty { await app.loadOrders() }
        }
    }

    private var header: some View {
        HStack(spacing: DS.Space.m) {
            Text(app.orders.isEmpty ? "订单" : "\(app.orders.count) 笔订单")
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.secondary)

            if !app.pendingOrders.isEmpty {
                HStack(spacing: 4) {
                    StatusDot(kind: .warning)
                    Text("\(app.pendingOrders.count) 笔待支付")
                        .font(DS.Font.caption)
                        .foregroundStyle(.orange)
                }
            }
            if !app.waitlistOrders.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 9))
                    Text("\(app.waitlistOrders.count) 笔候补中")
                        .font(DS.Font.caption)
                }
                .foregroundStyle(.purple)
            }

            Spacer()

            Button {
                Task { await app.loadOrders() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(app.ordersLoading)
        }
        .padding(.horizontal, DS.Space.xl)
        .frame(height: 44)
    }

    private var loading: some View {
        VStack(spacing: DS.Space.m) {
            Spacer()
            ProgressView().controlSize(.small)
            Text("正在查询订单…")
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func section(_ title: String, color: Color) -> some View {
        HStack {
            Text(title)
                .font(DS.Font.label)
                .foregroundStyle(color)
            Spacer()
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.top, DS.Space.l)
        .padding(.bottom, DS.Space.s)
    }

    /// 打开 12306 官方「未完成订单」页完成支付。
    /// 支付必须在官方站内完成，第三方无法代付。
    private func openPayPage() {
        // 抓包实测（#719 / #1777）：12306 的支付页是 view/lineUp_toPay.html，
        // 它内部会 POST payOrder/init 完成订单锁定并渲染收银台。
        // 之前用的 queryOrder/initNoComplete 只是「未完成订单列表」，
        // 打开后还得自己再点一次，多一步且容易迷路。
        let candidates = [
            "https://kyfw.12306.cn/otn/view/lineUp_toPay.html",
            "https://kyfw.12306.cn/otn/queryOrder/initNoComplete"
        ]
        for c in candidates {
            if let u = URL(string: c) {
                NSWorkspace.shared.open(u)
                app.showToast("已在浏览器打开 12306 支付页")
                return
            }
        }
    }

    /// 候补订单行。
    ///
    /// 12306 在 queryQueue 里给了相当完整的信息（抓包 #898）：
    /// 单号、状态、成功率、截止兑现时间、车次明细、乘车人、预付金额。
    /// 这些都用上，用户才不用回 12306 再查一遍。
    private func waitlistRow(_ w: WaitlistOrder) -> some View {
        let t = w.trains.first
        return HStack(spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t?.trainCode.isEmpty == false ? t!.trainCode : "候补")
                    .font(DS.Font.bodyStrong)
                Text(w.reserveNo.isEmpty ? "—" : w.reserveNo)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(DS.Palette.tertiary)
                    .lineLimit(1)
            }
            .frame(width: 118, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(t?.fromStation ?? "—") → \(t?.toStation ?? "—")")
                    .font(DS.Font.body)
                    .lineLimit(1)
                Text(t?.trainDateStr.isEmpty == false
                     ? t!.trainDateStr
                     : (t?.trainDate ?? ""))
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.tertiary)
            }
            .frame(width: 178, alignment: .leading)

            if let seat = t?.seatName, !seat.isEmpty {
                Text(seat)
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(width: 56, alignment: .leading)
            }

            Text(w.passengers.map(\.name).joined(separator: "、"))
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.secondary)
                .lineLimit(1)

            Spacer(minLength: DS.Space.s)

            // 成功率 + 截止兑现
            VStack(alignment: .trailing, spacing: 2) {
                if !w.rate.isEmpty {
                    Text("成功率 \(w.rate)%")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.purple)
                }
                if !w.realizeLimitTime.isEmpty {
                    Text("截止 \(w.realizeLimitTime)")
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(DS.Palette.tertiary)
                }
            }

            Text(w.statusName.isEmpty ? "候补中" : w.statusName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(w.awaitingPayment ? .orange : .purple)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4)
                    .fill((w.awaitingPayment ? Color.orange : Color.purple).opacity(0.12)))
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.m)
    }

    private func row(_ o: OrderRecord) -> some View {
        HStack(spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(o.trainCode.isEmpty ? "—" : o.trainCode)
                    .font(DS.Font.bodyStrong)
                Text(o.orderId)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(DS.Palette.tertiary)
            }
            .frame(width: 96, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(o.fromStation) → \(o.toStation)")
                    .font(DS.Font.body)
                Text(o.trainDate)
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.tertiary)
            }
            .frame(width: 170, alignment: .leading)

            if !o.seatTypeName.isEmpty {
                Text(o.seatTypeName)
                    .font(DS.Font.caption)
                    .foregroundStyle(DS.Palette.secondary)
                    .frame(width: 70, alignment: .leading)
            }

            Text(o.passengerNames)
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.secondary)
                .lineLimit(1)

            Spacer(minLength: DS.Space.s)

            if o.isPendingPay {
                Text("待支付")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(Color.orange.opacity(0.12)))

                // 12306 不支持第三方直接支付，只能引导到官方未完成订单页。
                // 没有这个入口时，用户抢到票后不知道去哪儿付，
                // 超时会自动取消订单。
                Button {
                    openPayPage()
                } label: {
                    Text("去支付")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 4)
                            .fill(DS.Palette.accent))
                }
                .buttonStyle(.plain)
                .help("在浏览器打开 12306 未完成订单页完成支付")
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.m)
    }
}
