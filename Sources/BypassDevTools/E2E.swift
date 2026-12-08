import Foundation
import BypassService
import BypassNet
import BypassDomain

// ⚠️ 仅在 DEBUG 构建编译。
// 本文件属于诊断工具，release 构建时整体排除，
// 确保产品二进制里不含任何探针符号或调试命令。

#if DEBUG

/// 端到端测试：对着本地 mock 服务器跑完整"查询 → 下单 → 出票"链路。
///
/// 这是唯一能在离线条件下验证下单代码真实行为的方式：
/// 之前 order/confirm/waitForOrder 这些代码从未被执行过。
///
/// 用法：
///   python3 Tests/mock_server.py 8899 &
///   BYPASS_BASE_URL=http://127.0.0.1:8899 ./BypassMac --e2e
public enum E2E {
    public static func run() -> Int32 {
        // 注意：不能在 main.swift 顶层用 DispatchSemaphore 阻塞主线程再等 async，
        // 那会与 MainActor 互等死锁（本项目已踩过两次）。
        // 这里把事件循环跑起来，用 RunLoop 等待，而不是阻塞主线程。
        nonisolated(unsafe) var done = false
        nonisolated(unsafe) var failed = 0

        Task.detached {
            let r = Runner()
            failed = await r.execute()
            done = true
            CFRunLoopStop(CFRunLoopGetMain())
        }

        let deadline = Date().addingTimeInterval(120)
        while !done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        if !done { print("❌ E2E 超时"); return 1 }
        return failed == 0 ? 0 : 1
    }

    public final class Runner {
        private let http = HttpSession()
        private var passed = 0
        private var failed = 0

        private func expect(_ ok: Bool, _ what: String, _ detail: String = "") {
            if ok { passed += 1 }
            else {
                failed += 1
                print("  ❌ \(what)\(detail.isEmpty ? "" : " — \(detail)")")
            }
        }

        func execute() async -> Int {
            print("== 端到端测试（mock: \(EP.base)）==")
            http.logger = { _, _, _ in }

            guard EP.base.contains("127.0.0.1") || EP.base.contains("localhost") else {
                print("❌ BYPASS_BASE_URL 未指向本地 mock，拒绝执行")
                return 1
            }

            // ── 1. 余票查询
            print("\n[1] 余票查询与解析")
            _ = StationStore.shared   // 预热（不直接使用）
            let tickets = TicketService(http: http)
            var cond = QueryCondition()
            cond.fromStation = Station(name: "北京南", telecode: "VNP", pinyin: "", short: "")
            cond.toStation = Station(name: "上海虹桥", telecode: "AOH", pinyin: "", short: "")
            cond.onlyCanBuy = false

            var trains: [TrainResult] = []
            do {
                trains = try await tickets.query(cond)
                expect(trains.count == 3, "解析出 3 趟车", "实际 \(trains.count)")
                if let g1 = trains.first(where: { $0.trainCode == "G1" }) {
                    expect(g1.startTime == "08:00", "G1 发车时刻")
                    expect(g1.duration == "04:30", "G1 历时")
                    expect(g1.seat(.ze)?.isAvailable == true, "G1 二等座有票")
                    expect(g1.seat(.swz)?.text == "3", "G1 商务座余 3")
                    expect(!g1.secretStr.isEmpty, "G1 secretStr 非空")
                } else {
                    expect(false, "找到 G1")
                }
                // 动卧车不应出现硬卧
                if let d5 = trains.first(where: { $0.trainCode == "D5" }) {
                    expect(d5.seat(.yw) == nil, "D5(动卧) 不应有硬卧")
                    expect(d5.seats.contains { $0.type == .srrb }, "D5 应识别出动卧")
                }
            } catch {
                expect(false, "查询失败", error.localizedDescription)
                return failed
            }

            // ── 2. 乘客
            print("\n[2] 乘客")
            let login = LoginService(http: http)
            login.logger = { _, _, _ in }
            var pax: [Passenger] = []
            do {
                pax = try await login.fetchPassengers()
                // 不写死人数：mock 里乘客会随测试需要增减。
                // 断言「能拉到」+「字段被正确解析」才是这个用例的本意。
                expect(!pax.isEmpty, "拉到乘客", "实际 \(pax.count)")
                expect(pax.first?.name == "示例乘客", "首位乘客姓名")
                expect(pax.allSatisfy { !$0.idNo.isEmpty }, "证件号已解析")
                expect(pax.allSatisfy { !$0.name.isEmpty }, "姓名已解析")
                // 多乘客支持：mock 至少给了 3 人
                expect(pax.count >= 3, "mock 提供多名乘客（验证一单多票）",
                       "实际 \(pax.count)")
            } catch {
                expect(false, "乘客接口失败", error.localizedDescription)
            }
            guard !pax.isEmpty else { return failed }

            // ── 3. 完整下单
            print("\n[3] 下单链路")
            let order = OrderService(http: http)
            var logged: [String] = []
            order.logger = { _, text, _ in logged.append(text) }

            let target = trains.first(where: { $0.trainCode == "G1" }) ?? trains[0]
            let seat = SeatType.ze
            do {
                // 逐步验证，便于定位
                // 顺序照抓包：submitOrderRequest → initDc
                var ctx = OrderService.Context()
                ctx = try await order.submit(train: target, cond: cond, ctx: ctx)
                expect(true, "submitOrderRequest 通过")

                ctx = try await order.initDc(into: ctx)
                expect(ctx.repeatToken == "MOCK_REPEAT_TOKEN_1234567890", "initDc 取到 token",
                       ctx.repeatToken)
                expect(ctx.leftTicketStr == "MOCK_LEFT_TICKET_STR", "initDc leftTicketStr")
                expect(ctx.keyCheckIsChange == "MOCK_KEY_CHECK", "initDc key_check_isChange")

                ctx = try await order.queueCount(train: target, seat: seat, ctx: ctx)
                expect(true, "getQueueCountAsync 参数校验通过（mock 会拒绝错误参数）")

                ctx = try await order.confirm(passengers: pax, seat: seat, ctx: ctx)
                expect(true, "confirmSingleForQueueAsys 参数校验通过")

                let res = try await order.waitForOrder(ctx: ctx)
                // 前两次排队，第三次出号
                expect(res.2 == true || res.0 != nil, "queryOrderWaitTime 返回可解析")

                // 再轮询直到拿到订单号
                var orderId: String? = res.0
                var tries = 0
                while orderId == nil && tries < 5 {
                    tries += 1
                    try await Task.sleep(nanoseconds: 200_000_000)
                    let r2 = try await order.waitForOrder(ctx: ctx)
                    orderId = r2.0
                }
                expect(orderId == "E123456789", "最终拿到订单号", orderId ?? "nil")
            } catch {
                expect(false, "下单失败", error.localizedDescription)
            }

            // ── 4. 抢票引擎整体流程
            print("\n[4] 抢票引擎")
            await engineTest(cond: cond, trains: trains, passengers: pax)

            // ── 5. 会话过期识别
            print("\n[5] 会话过期识别")
            do {
                // 让 mock 返回 isRelogin=Y
                _ = try? await http.postForm(EP.base + "/__expire", [:])
                let bad = OrderService(http: http)
                bad.logger = { _, _, _ in }
                var ctx = OrderService.Context()
                ctx = try await bad.submit(train: target2(trains), cond: cond, ctx: ctx)
                ctx = try await bad.initDc(into: ctx)
                do {
                    _ = try await bad.queueCount(train: target2(trains), seat: door, ctx: ctx)
                    expect(false, "isRelogin=Y 时应抛错")
                } catch {
                    expect(error.isSessionExpired, "isRelogin=Y 被识别为会话过期",
                           error.localizedDescription)
                }
                _ = try? await http.postForm(EP.base + "/__reset", [:])
            } catch {
                expect(false, "会话过期场景执行失败", error.localizedDescription)
            }

            print("\n" + String(repeating: "─", count: 50))
            if failed == 0 {
                print("✅ E2E 全部通过（\(passed) 项断言）")
            } else {
                print("❌ E2E 失败 \(failed) 项 / 共 \(passed + failed) 项")
            }
            return failed
        }

        private func target2(_ list: [TrainResult]) -> TrainResult {
            list.first(where: { $0.trainCode == "G1" }) ?? list[0]
        }

        private var door: SeatType { .ze }

        @MainActor
        private func engineTest(cond: QueryCondition, trains: [TrainResult],
                                passengers: [Passenger]) async {
            let engine = GrabEngine(http: http)
            nonisolated(unsafe) var hit = false
            nonisolated(unsafe) var hitInfo = ""

            var task = GrabTask(name: "E2E", condition: cond,
                                trains: ["G1"], seats: [.ze], passengers: passengers)
            task.interval = 0.5
            task.autoSubmit = true
            task.isEnabled = true
            engine.addTask(task)

            engine.onSuccess = { _, train, seat, oid in
                hit = true
                hitInfo = "\(train.trainCode) \(seat.displayName) 订单 \(oid)"
            }

            engine.startAll()

            // 轮询等待，不用 semaphore 阻塞
            let deadline = Date().addingTimeInterval(30)
            while !hit && Date() < deadline {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            SoundPlayer.shared.stop()

            if hit {
                print("  ✅ 引擎命中并出票：\(hitInfo)")
                expect(true, "引擎成功抢票")
                expect(!engine.running, "命中后自动停止")
            } else {
                expect(false, "引擎在 30s 内完成抢票",
                       engine.logs.suffix(5).map(\.text).joined(separator: " | "))
            }
            engine.stopAll()
        }
    }
}

#endif
