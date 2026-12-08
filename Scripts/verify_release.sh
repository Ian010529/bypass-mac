#!/bin/bash
# release 产物安全检查。
#
# 存在的意义：曾经 BypassDevTools 被产品 target 依赖，
# 导致 --flowprobe 等命令进入 release 二进制，
# 任何人执行 `BypassMac --flowprobe` 都会在真实账号上下真单。
# 这个脚本把「release 必须干净」变成可自动验证的断言。

set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/build/BypassMac.app/Contents/MacOS/BypassMac"

if [ ! -f "$BIN" ]; then
  echo "❌ 未找到产物: $BIN"
  exit 1
fi

fail=0
check() {
  local label="$1" expect="$2" actual="$3"
  if [ "$actual" = "$expect" ]; then
    printf "  ✅ %-24s %s\n" "$label" "$actual"
  else
    printf "  ❌ %-24s %s（期望 %s）\n" "$label" "$actual" "$expect"
    fail=1
  fi
}

echo "release 产物检查: $BIN"
echo "  大小: $(stat -f %z "$BIN") 字节"
echo

# 1. 探针 / 测试符号
n=$(nm -gU "$BIN" 2>/dev/null | grep -cE 'Probe|OfflineTests|DevSeeds|E2E' || true)
check "探针符号" "0" "$n"

# 2. 调试命令（逐条）
for flag in flowprobe skiplogin seedtask notifyprobe successprobe showresults autoquery; do
  n=$(strings "$BIN" 2>/dev/null | grep -c -- "--$flag" || true)
  check "--$flag" "0" "$n"
done

# 3. 危险函数名
for sym in runFlowProbe triggerSuccessForTest DevSeeds applyIfNeeded; do
  n=$(strings "$BIN" 2>/dev/null | grep -c "$sym" || true)
  check "$sym" "0" "$n"
done

# 4. 调试用 /tmp 路径
n=$(strings "$BIN" 2>/dev/null | grep -c '/tmp/bypass-' || true)
check "/tmp/bypass-*" "0" "$n"

# 4b. Sparkle 内嵌与 rpath
if [ -d "$ROOT/build/BypassMac.app/Contents/Frameworks/Sparkle.framework" ]; then
  printf "  ✅ %-24s %s\n" "Sparkle.framework" "已内嵌"
else
  printf "  ❌ %-24s %s\n" "Sparkle.framework" "缺失（自动更新会崩）"
  fail=1
fi

# 通用二进制（arm64 + x86_64）每个架构各有一条 rpath，因此期望 ≥1
n=$(otool -l "$BIN" 2>/dev/null | grep -c "@executable_path/../Frameworks" || true)
if [ "$n" -ge 1 ]; then
  printf "  ✅ %-24s %s\n" "rpath Frameworks" "$n"
else
  printf "  ❌ %-24s %s（期望 ≥1）\n" "rpath Frameworks" "$n"
  fail=1
fi

# 5. 版本号已写入
V=$(plutil -extract CFBundleShortVersionString raw \
      "$ROOT/build/BypassMac.app/Contents/Info.plist" 2>/dev/null || echo "?")
echo "  ℹ️  CFBundleShortVersionString = $V"

echo
if [ "$fail" -ne 0 ]; then
  echo "❌ 检查未通过：release 产物里仍有调试代码"
  exit 1
fi
echo "✅ release 产物干净"
