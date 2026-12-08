/*
 * 分流抢票（Bypass）动态分析脚本
 *
 * 目标：读出原版「定时抢票」的真实行为
 *   · 各定时/等待参数的默认值与运行时值
 *   · 准点算法（ExactlyOnTimeAhead / Max / V1）的实际计算
 *   · 定时器启动时机与轮询节奏
 *
 * 原理：DNGuard 加密的是 IL 方法体，但属性访问器最终会被 JIT 成原生代码。
 * 我们 hook 属性的 get_/set_ 方法（按 MethodDef token 或名字解析），
 * 在调用时打印值。不修改任何逻辑，只观察。
 */

const KEY_PROPS = [
  // 定时
  "TimedStartValue", "StartTimeStr", "TimerAdvanceTime",
  "ExactlyOnTimeAhead", "ExactlyOnTimeMax", "ExactlyOnTimeV1",
  // 延迟提交
  "DelayedSubmit", "DelayedSubmitTime", "SliderDelay",
  // 等待策略
  "FastWaitTime", "FrequentWaitTime", "ErrorWaitTime", "SystemBusyWait",
  "TooManyWaitTime", "QueueTimeOut", "CheckWaitTime", "CheckMyorderTime",
  "CheckLoadInterval", "RefreshTime", "RetryTime", "MinInterval", "MaxInterval",
  // 任务
  "MaxTaskCount", "PauseTaskCount", "PauseTaskTime",
  // 支付
  "AutoPaySave", "PayTimeOut"
];

const seen = new Set();
let seq = 0;

function ts() {
  const d = new Date();
  return d.toISOString().substr(11, 12);
}

function emit(tag, name, kind, detail) {
  seq++;
  console.log(`[${ts()}] #${String(seq).padStart(4, "0")} ${tag} ${name}${kind ? "(" + kind + ")" : ""} ${detail}`);
}

/* ── 方案 A：Managed 层 hook（最准，需要 .NET 运行时）──
 * 通过 Mono/CLR 桥拦截方法。frida-clr 在 Windows 上支持 .NET Framework。
 * 若不可用则自动回退到方案 B。
 */
function tryManagedHook() {
  let clr = null;
  try {
    clr = Frida.require ? null : null;
  } catch (e) {}

  // frida-clr 的 API：Module.load('mscorlib.dll') 后可枚举类型
  if (typeof CLR === "undefined" && typeof Il2Cpp === "undefined") {
    return false;
  }
  return false; // 当前回退到 B
}

/* ── 方案 B：原生层 hook ──
 * 属性访问器 JIT 后是普通 x86 方法。我们按「IL 方法体 → JIT 地址」映射 hook。
 * 但 JIT 地址运行时才确定，需要先枚举。
 *
 * 实用做法：hook JIT 编译器本身（clrjit.dll 的 compileMethod），
 * 在编译每个方法时读取其 MethodDef token，匹配目标属性名，然后转交原生 hook。
 */

const jitHooks = [];

function hookJIT() {
  const jitNames = ["clrjit.dll", "mscorjit.dll"];
  let jit = null;
  for (const n of jitNames) {
    try { jit = Process.getModuleByName(n); break; } catch (e) {}
  }
  if (!jit) {
    emit("!", "JIT", "", "未找到 clrjit/mscorjit，无法在 JIT 层拦截");
    return false;
  }
  emit("+", "JIT", "", `已定位 ${jit.name} @ ${jit.base}`);

  // compileMethod(ICorJitInfo*, CORINFO_METHOD_INFO*, flags, BYTE**, ULONG*)
  const candidates = ["compileMethod", "getJit", "_compileMethod"];
  let addr = null;
  for (const c of candidates) {
    try {
      const a = jit.getExportByName(c);
      if (a) { addr = a; emit("+", "JIT", c, `导出 @ ${a}`); break; }
    } catch (e) {}
  }
  if (!addr) {
    emit("!", "JIT", "", "未找到 compileMethod 导出（可能是 CLR 内部符号）");
    return false;
  }
  return true;
}

/* ── 方案 C：兜底 —— 定时器/网络行为观察 ──
 * 即使拿不到变量值，也能看清节奏：
 *   · System.Timers.Timer.Interval 的 setter
 *   · Thread.Sleep / Task.Delay 的实参
 *   · WinHTTP/WinINet 请求时序
 */
function hookTiming() {
  // Thread.Sleep(int ms)
  try {
    const k32 = Process.getModuleByName("kernel32.dll");
    const sleep = k32.getExportByName("Sleep");
    Interceptor.attach(sleep, {
      onEnter(args) {
        const ms = args[0].toInt32();
        if (ms >= 10 && ms <= 600000) {
          emit("⏱", "Sleep", "ms", String(ms));
        }
      }
    });
    emit("+", "kernel32!Sleep", "", "已 hook");
  } catch (e) {
    emit("!", "Sleep", "", e.message);
  }

  // kernel32!WaitForSingleObject —— 定时器等待常见
  try {
    const k32 = Process.getModuleByName("kernel32.dll");
    const wfso = k32.getExportByName("WaitForSingleObject");
    Interceptor.attach(wfso, {
      onEnter(args) {
        const ms = args[1].toUInt32();
        if (ms > 0 && ms <= 600000) {
          emit("⏱", "WaitForSingleObject", "ms", String(ms));
        }
      }
    });
    emit("+", "WaitForSingleObject", "", "已 hook");
  } catch (e) {}
}

/* ── 方案 D：WinHTTP 请求时序（看真实轮询间隔）── */
function hookNetwork() {
  const targets = [
    ["winhttp.dll", "WinHttpSendRequest"],
    ["wininet.dll", "HttpSendRequestW"],
    ["wininet.dll", "HttpSendRequestA"],
  ];
  for (const [mod, fn] of targets) {
    try {
      const m = Process.getModuleByName(mod);
      const a = m.getExportByName(fn);
      Interceptor.attach(a, {
        onEnter(args) {
          emit("🌐", fn, "", "");
        }
      });
      emit("+", `${mod}!${fn}`, "", "已 hook");
    } catch (e) {}
  }
}

/* ── 启动 ── */
emit("=", "start", "", "分流抢票动态分析");
emit("=", "pid", "", String(Process.id) + "  " + Process.arch);

const loaded = Process.enumerateModules().map(m => m.name.toLowerCase());
emit("=", "modules", "", String(loaded.length) + " 个");
for (const m of ["clrjit.dll", "mscorjit.dll", "clr.dll", "mscorwks.dll",
                 "mscorlib.dll", "HVMRuntm.dll", "system.dll", "system.timers.dll"]) {
  if (loaded.includes(m)) emit("+", "loaded", "", m);
}

hookTiming();
hookNetwork();
hookJIT();

// 定期输出一次存活与模块变化（用于发现延迟加载的 CLR）
let tick = 0;
const iv = setInterval(() => {
  tick++;
  if (tick > 120) { clearInterval(iv); return; }
  const now = Process.enumerateModules().map(m => m.name.toLowerCase());
  for (const n of ["clrjit.dll", "clr.dll", "mscorwks.dll", "HVMRuntm.dll"]) {
    if (now.includes(n) && !loaded.includes(n)) {
      loaded.push(n);
      emit("+", "late-load", "", n);
    }
  }
}, 1000);
