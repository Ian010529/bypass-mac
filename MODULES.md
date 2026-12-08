# 模块划分

依赖只能向下，不可反向。每一层都是独立 Swift target，编译器强制边界。

```
BypassMac        可执行入口（极薄）
  ↓
BypassDevTools   诊断工具（产品不链接）
  ↓
BypassUI         SwiftUI 视图 + 视图模型
  ↓
BypassService    业务逻辑
  ↓
BypassNet        HTTP 传输
  ↓
BypassDomain     纯模型，零依赖
```

## 各层职责

| Target | 职责 | 禁止 |
|---|---|---|
| **BypassDomain** | 领域模型与值对象：车站、车次、席别、任务、查询条件、日志、间隔格式化 | 不得 import 任何其他层；不得有网络/UI/文件 IO |
| **BypassNet** | HTTP 传输：`HttpSession`（限流、代理、重试）、`CookieStore`（会话持久化） | 不得 import Service/UI；不得知道 12306 业务语义 |
| **BypassService** | 12306 语义：登录、余票、下单、候补、抢票引擎、车站、持久化、系统集成 | 不得 import UI |
| **BypassUI** | 视图与视图模型：`AppState`、各 Screen/Component/Design，对外只暴露 `AppEntry` | 不得被 Service 反转依赖 |
| **BypassDevTools** | 诊断：离线断言、E2E、审计探针、调试预置 `DevSeeds` | 产品 release 不调用 |
| **BypassMac** | 入口：解析参数 → 交给 `AppEntry` | 不得直接引用 `AppState` 内部字段 |

## 目录

```
Sources/
  BypassDomain/
    Model/      Station Train Passenger GrabTask Query Log
    Value/      Order Proxy IntervalFormat DebugFlags
  BypassNet/
    Transport/  HttpSession
    Session/    CookieStore
  BypassService/
    Login/      LoginService
    Ticket/     TicketService
    Order/      OrderService OrderOutcome OrderQueryService
    Waitlist/   WaitlistService
    Grab/       GrabEngine ScheduleTimer
    Station/    StationStore StationPriority
    Persist/    Store
    Support/    ExtraInfoService SystemIntegration
  BypassUI/
    State/      AppState AppEntry
    Screen/     RootView RootGate LoginGateView QueryView ResultsPane
                TasksView OrdersView LogsView SettingsView
    Component/  PassengerPicker SuccessOverlay
    Design/     DesignSystem ResultGrid
  BypassDevTools/
    OfflineTests E2E Bench DevSeeds WindowProbe
    + 审计探针（SearchAudit FromAudit HbProbe TrainLookup ...）
  BypassMac/
    App/        App.swift Entry.swift
  DevToolsCLI/
    main.swift  诊断命令入口（bypass-devtools）
```

## 关键约束

1. **UI 对外只有一个门面 `AppEntry`**：入口层不需要知道 `AppState` 有哪些字段。
2. **`CookieStore` 的存储目录由 `Store` 注入**，避免传输层反向依赖持久化层。
3. **`IntervalFormat` 下沉到 Domain**，测试不再引用 UI 类型。
4. **`DebugFlags` 在 Domain**，各层可读，由入口置位。
5. **调试预置全部在 `DevSeeds`**，产品代码无 `if flag` 分支。

## 构建

```bash
swift build                 # 全部
swift build --target BypassService   # 单层
./Scripts/build_app.sh release       # 打包 .app
.build/debug/bypass-devtools --test  # 离线断言
```
