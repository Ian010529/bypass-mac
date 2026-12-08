# 分流抢票 · Mac 原生版

把 Windows 版「分流抢票 Bypass 1.1.9.9」的功能，用 Swift / SwiftUI 重写为原生 macOS App。

> 仅用于个人学习与自用。请遵守 12306 使用条款，勿用于代购、倒票等行为。

---

## 为什么是重写，不是移植

原程序是 **PE32 / i386、.NET Framework 4.5.2 WinForms** 应用，依赖：

- `System.Windows.Forms` + `System.Drawing`（macOS 无对应运行时）
- `Microsoft.Web.WebView2`（Windows 专属内嵌 Chromium）
- 42 个 Win32 P/Invoke：`user32` / `wininet` / `winmm` / `sensapi` / `SHOpenFolderAndSelectItems` 等
- 清单要求 `requestedExecutionLevel=highestAvailable`（管理员权限）
- **DNGuard HVM** 保护：12545/12619 个方法体被搬运到私有字节码，由 `HVMRuntm.dll` 的原生 x86 解释器执行；`#US` 字符串堆被清空到只剩 4 条（内容是 *"DNGuard library not loaded!"* / *"A newer version of DNGuard Runtime library is needed…"*）

因此不存在"解包还原成 IL 再重新编译"的路径——磁盘上根本没有可解密还原的那份 IL。做法只能是：**按功能行为重写**。协议规格通过实机抓包与公开接口行为确认。

---

## 已实现

| 模块 | 说明 |
|---|---|
| HTTP 会话层 | 独立 Cookie、统一 UA/Referer、可选 HTTP/SOCKS5 代理、请求节流 |
| 车站数据 | 从 12306 拉取 `station_name.js`（3423 站），本地缓存 7 天，支持名称/拼音/电报码搜索 |
| 余票查询 | `queryG` 端点，自动跟随服务端 `c_url` 迁移指令 |
| 车次解析 | 字段下标经真实响应校验（见下） |
| 筛选排序 | 车次类型、发到时刻、历时、席别、仅可网购；按出发/历时/车次排序 |
| 扫码登录 | `create-qr64 → checkqr → uamtk → uamauthclient`，含设备 cookie 下发 |
| 乘客 | 登录后拉取乘客列表并勾选参与抢票 |
| 下单流程 | `initDc → submitOrderRequest → checkOrderInfo → getQueueCount → confirmSingleForQueue → queryOrderWaitTime → resultOrder` |
| 抢票引擎 | 多任务并发轮询、席别优先级、命中即下单、互斥下单、成功自动停止 |
| 系统集成 | 提示音（支持自定义音频/循环）、系统通知、防休眠（IOPMAssertion）、服务器时间校准 |
| 界面 | SwiftUI 四栏：车票查询 / 抢票任务 / 运行日志 / 设置 |

### 余票字段下标（实测校准）

对某日 53 趟车的真实响应做**约束求解 + 全样本一致性校验**，最终映射零违反：

| 下标 | 席别 | 校正依据 |
|---|---|---|
| 20 | 优选一等座 (D) | 与 `[34]` 含 `D` 的 12 趟车**完全一致** |
| 23 | 软卧 / 动卧 | 动卧车按 `[34]` 的 `J`/`I` 区分 |
| 26 | 无座 (W) | 53 趟中 52 趟非空 |
| 28 | 硬卧 (3) | K/Z 车非空 |
| 29 | 硬座 (1) | Z 车非空 |
| 30 | 二等座 (O) | — |
| 31 | 一等座 (M) | 46 趟非空 |
| 32 | 商务座 (9) | — |

> 常见博客流传的映射（26=无座, 29=硬座, 30=二等…）与实际有出入，本项目以下标 20 为优选一等座、23/28 为卧铺等实测结论为准。

### 接口校准（依据官方前端 JS）

从 12306 官方前端 bundle `queryLeftTicket_end_js.js`（`scriptVersion=1.95066`）中
直接提取真实请求参数，修正了三处凭经验会写错的地方：

| 接口 | 实际参数（官方 JS） | 常见误区 |
|---|---|---|
| `confirmPassenger/getQueueCountAsync` | `train_date, train_no, stationTrainCode, seatType, fromStationTelecode, toStationTelecode, leftTicket, purpose_codes, isCheckOrderInfo` | 多传 `train_location`、少传 `isCheckOrderInfo` |
| `confirmPassenger/confirmSingleForQueueAsys` | `passengerTicketStr, oldPassengerStr, randCode, purpose_codes, key_check_isChange, leftTicketStr, train_location, choose_seats, seatDetailType` | **不带 `tour_flag`** |
| `confirmPassenger/confirmSingle` | `passengerTicketStr, oldPassengerStr, tour_flag, randCode, purpose_codes, key_check_isChange, train_location, choose_seats, seatDetailType` | **不带 `leftTicketStr`** |
| `confirmPassenger/getPassengerDTOs` | POST 空参（前端 `isTakeParam:false`，不附加 token） | 误用 `/otn/passengers/query` |

普通下单与候补是两条独立链路：
- 普通：`submitOrderRequest → getQueueCountAsync → confirmSingleForQueueAsys → queryOrderWaitTime`
- 候补：`afterNate/chechFace → afterNate/submitOrderRequest → afterNate/getSuccessRate`

> `REPEAT_SUBMIT_TOKEN` 并不是每个接口手写的参数，而是 12306 前端对**所有 POST
> 的全局包装**自动附加（JS 中 `r.REPEAT_SUBMIT_TOKEN=a`）。本项目显式传入等价。

### 登录链路（依据官方 login_new_v20260207.js）

| 动作 | 接口 | 方式与参数 |
|---|---|---|
| 生成二维码 | `/passport/web/create-qr64` | POST `appid=otn` |
| 轮询扫码 | `/passport/web/checkqr` | POST `RAIL_DEVICEID, RAIL_EXPIRATION, uuid, appid` |
| 换登录态 | `/passport/web/auth/uamtk` → `/otn/uamauthclient` | POST `appid` / `tk` |
| 本地登录 | `/otn/login/loginAysnSuggest` | POST `loginUserDTO.user_name`, `userDTO.password`(base64), `randCode` |
| 图形验证码 | `/otn/passcodeNew/getPassCodeNew` | GET `module=login&rand=sjrand` |
| 校验验证码 | `/otn/passcodeNew/checkRandCodeAnsyn` | POST `randCode`, `rand`；返回 `data=="N"` 为错 |
| 滑块 | `/otn/slide/loginSlide` | 已识别但不自动破解，界面提示改用扫码 |

`checkqr` 的 `result_code` 语义（官方注释）：
`0` 未识别 / `1` 已扫码待授权 / `2` 登录成功 / `3` 已失效 / `5` 系统异常。
实测该字段可能以**字符串** `"0"` 返回，故统一用宽松数值解析。

### 踩过的坑

1. **`Accept-Encoding` 必须为 `identity`**：12306 对含 `gzip` 的请求返回 302 跳首页。
2. **`httpAdditionalHeaders` 会被 `URLRequest` 覆盖**：必须逐请求显式注入 UA 等头，否则实际只发出 `Referer`，被当作机器人。
3. **接口端点会迁移**：旧端点返回 `{"c_url":"leftTicket/queryG","status":false}`，需跟随；`c_url` 是相对 `/otn/` 的路径。
4. **IP 级限流**：高频请求会被立刻拦截。表现是 `302 → /mormhweb/logFiles/error.html`，
   冷却窗口可达数分钟。
5. **URLSession 会自动跟随 302**：把"封禁跳转"透明变成"200 + error 页面 HTML"，
   既掩盖真实状态码也让日志无法定位。已用自定义 `URLSessionTaskDelegate` 禁止跟随，
   现在能如实看到 `302`。
6. **风控判定不能靠"页面含某关键词"**：曾把"含 `铁路客户服务中心`"当拦截依据，
   但那是 12306 正常页面的通用标题，导致**把成功响应误判成封禁并自我阻断**。
   现在只认强信号：`302 → error.html`，或 `3xx + 空 body`。
7. **时间校准不要打根路径**：`HEAD https://kyfw.12306.cn/` 会 302 到门户，
   既拿不到 `Date` 头又有计入风控风险。改用静态资源 `station_name.js`。

---

## 构建

需要 Swift 5.9+（Xcode Command Line Tools 即可）。

```bash
./Scripts/build_app.sh release     # 产出 build/BypassMac.app
open build/BypassMac.app
```

> 沙盒环境下 SwiftPM 的内层 `sandbox-exec` 会失败，脚本已加 `--disable-sandbox`，
> 并把编译缓存重定向到 `.build-cache/`。

### 无界面自检

```bash
.build/debug/BypassMac --selftest
```

覆盖：服务器时间、车站库、会话建立、余票查询、车次/席位解析、筛选、二维码出码。

---

## 验证状态

| 能力 | 状态 | 依据 |
|---|---|---|
| 车站库（3423 站） | ✅ 实测通过 | `--selftest` |
| 余票查询 | ✅ 实测通过（54 趟） | `--selftest` |
| 车次/席位解析 | ✅ 47 项断言 | `--test`（真实响应夹具） |
| 筛选排序 | ✅ 断言覆盖 | `--test` |
| 服务器时间校准 | ✅ 实测 ±200ms | `--selftest` |
| 扫码出码 | ✅ 实测通过 | `--selftest` |
| 扫码确认 / 乘客 / 下单 | ⏳ 待真实账号实测 | 已按官方 JS 参数实现 |
| 候补 | ⏳ 待实测 | `secretList` 公式已断言校验 |
| 定时开抢 / 提醒音 / 通知 / 防休眠 / 代理 | ✅ 已实现 | — |
| 持久化（任务/设置）+ 日志落盘 | ✅ 实测通过 | `--boot` |
| 免扫码恢复登录 | ✅ 已实现（乘客接口探针） | 待实测 |
| 提示音选择/试听/删除 | ✅ 已实现 | — |
| App 图标 | ✅ 已生成并嵌入 | `AppIcon.icns` |
| 票价 / 经停站查询 | ✅ 已实现（按官方 JS 参数） | 待联网复验 |

### 离线回归

```bash
.build/debug/BypassMac --test      # 47 项断言，不联网
```

本机仅装 Command Line Tools（不含 XCTest），故用内置断言框架而非 XCTest。

> 该回归已捕获一个真实缺陷：动卧列车（`[34]` 含 `J`/`I`）没有硬卧，
> 第 28 列应为动卧而非硬卧，已修正。

## 自定义提示音

把 `mp3` / `wav` / `m4a` 放进 App 包内 `Contents/Resources/Music/`（或在工程根建 `Music/`，构建时自动拷贝）。
为空则使用系统提示音。

---

## 并发与正确性

干净重建时编译器暴露了一个真实缺陷：在 `@MainActor` 类里用 `NSLock` 跨 `await`
持锁。Swift 6 会把它当错误，且存在死锁风险。已改为 actor 隔离的标志位
（本类本就是 `@MainActor`，任务体天然串行）。当前**零警告**构建。

## 数据与日志

数据目录（可用环境变量 `BYPASS_DATA_DIR` 覆盖，便于便携部署）：

```
~/Library/Application Support/BypassMac/
├── config.json           任务、代理、设置（原子写）
├── stations.json         车站库缓存（7 天）
└── Logs/
    └── YYYY-MM-DD.log    按日切分的运行日志，保留 30 天
```

对应原版「Log 文件夹按日切分 / 配置按文件夹区分」的语义。
设置页可直接打开目录、查看保存错误、导出诊断包。

> 若在受限环境（如自动化沙盒）运行，`~/Library/Application Support` 可能被拒写
> （`NSCocoaErrorDomain 513 / EPERM`）。此时用 `BYPASS_DATA_DIR` 指向可写目录即可：
> ```bash
> BYPASS_DATA_DIR=/tmp/bypass-data ./build/BypassMac.app/Contents/MacOS/BypassMac
> ```

## 三个关键启动陷阱

1. **bootstrap 不能挂在 `.task` 上**：窗口未渲染时整个初始化会静默不执行。
   已移到 `applicationDidFinishLaunching`（幂等，`AppState.shared` 单例共享）。
2. **`open --env` 不传环境变量**：验证时需直接执行 `.app/Contents/MacOS/BypassMac`。
3. **不要在 `main.swift` 顶层用 `DispatchSemaphore` 阻塞主线程**再 `await MainActor.run`，
   会与 MainActor 互等死锁。无界面模式只做同步验证。

## 目录

```
bypass-mac/
├── Sources/BypassMac/
│   ├── main.swift              入口（含 --selftest）
│   ├── BypassMacApp.swift      App
│   ├── AppState.swift          全局状态
│   ├── Models.swift            车站/车次/席别/乘客/任务/日志
│   ├── Net/Network.swift       HTTP 会话、代理、节流
│   ├── Services/
│   │   ├── Stations.swift      车站库
│   │   ├── TicketService.swift 余票查询与解析
│   │   ├── Login.swift         扫码登录
│   │   ├── Order.swift         下单链路
│   │   ├── GrabEngine.swift    抢票引擎
│   │   └── SystemIntegration.swift  提示音/通知/防休眠/时间校准
│   └── UI/                     SwiftUI 界面
├── Scripts/build_app.sh
└── capture/                    抓包装置（分析原程序协议用）
```
