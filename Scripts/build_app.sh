#!/bin/zsh
# 构建 BypassMac.app
set -e
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/BypassMac.app"
CONFIG=${1:-release}
# ARCH: arm64 | x86_64 | universal（默认 universal）
# 分架构发布时用 arm64 / x86_64，各自带独立的 appcast。
ARCH=${2:-${ARCH:-universal}}

# 版本号从 VERSION 文件读取，避免硬编码在脚本里。
# 支持 BUILD_NUMBER 环境变量覆盖（CI 用）。
VERSION=$(cat "$ROOT/VERSION" 2>/dev/null | tr -d '\n' | tr -d ' ')
[ -z "$VERSION" ] && VERSION="0.0.0"
BUILD_NUMBER=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
# 短版本号形如 1.0.0；CFBundleVersion 用递增整数或时间戳
echo "版本: $VERSION ($BUILD_NUMBER)"

export CLANG_MODULE_CACHE_PATH="$ROOT/.build-cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.build-cache/swiftpm"

echo "[1/5] swift build ($CONFIG / $ARCH)"

GITOK=(env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository GIT_CONFIG_VALUE_0=all)

if [ "$ARCH" = "x86_64" ]; then
  # 交叉编译：只产出 x86_64（Intel Mac 专用包）
  "${GITOK[@]}" swift build -c "$CONFIG" --triple x86_64-apple-macosx13.0 \
    --disable-sandbox --cache-path .build-cache/spm-x86 \
    --scratch-path .build-x86 2>&1 \
    | grep -vE "not accessible|disabling user-level" || true
  BIN="$ROOT/.build-x86/$CONFIG/BypassMac"
else
  swift build -c "$CONFIG" --disable-sandbox \
    --cache-path .build-cache/spm --scratch-path .build 2>&1 \
    | grep -vE "not accessible|disabling user-level" || true
  BIN="$ROOT/.build/$CONFIG/BypassMac"
fi
[ -x "$BIN" ] || { echo "构建失败：找不到 $BIN"; exit 1; }

echo "[2/5] 组装 App bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Music"
cp "$BIN" "$APP/Contents/MacOS/BypassMac"

case "$ARCH" in
  arm64)  FEED_NAME="appcast-arm64.xml" ;;
  x86_64) FEED_NAME="appcast-x86_64.xml" ;;
  *)      FEED_NAME="appcast.xml" ;;
esac
echo "架构: $ARCH   更新源: $FEED_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>BypassMac</string>
    <key>CFBundleDisplayName</key>     <string>分流抢票</string>
    <key>CFBundleExecutable</key>      <string>BypassMac</string>
    <key>CFBundleIconFile</key>        <string>AppIcon</string>
    <key>CFBundleIdentifier</key>      <string>local.bypass.mac</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>${VERSION}</string>
    <key>CFBundleVersion</key>         <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>  <string>13.0</string>
    <key>NSHighResolutionCapable</key> <true/>
    <key>LSApplicationCategoryType</key> <string>public.app-category.utilities</string>
    <!-- 自动更新（Sparkle 2） -->
    <!-- SUFeedURL 按架构区分。
         为什么：如果两种架构共用一个 appcast，Intel 用户会收到
         arm64-only 的更新包，更新完 App 直接无法启动。
         因此拆发布时每个架构必须指向自己的 feed。 -->
    <key>SUFeedURL</key>
    <string>https://ian010529.github.io/bypass-mac/${FEED_NAME}</string>
    <!-- EdDSA 公钥：与私钥配对，私钥只在本机 Keychain -->
    <key>SUPublicEDKey</key>
    <string>vf1JP5pRzjIx5bgydKMfRw2prKZ4zi/sWMjkPkTF6JI=</string>
    <!-- 后台检查间隔（秒）：6 小时 -->
    <key>SUScheduledCheckInterval</key>
    <integer>21600</integer>
    <!-- 启动后自动检查 -->
    <key>SUEnableAutomaticChecks</key><true/>
    <!-- 更新包在后台下载，就绪后再提示 -->
    <key>SUAutomaticallyUpdate</key><true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key><true/>
    </dict>
</dict>
</plist>
PLIST

echo "[3/5] 图标与自定义提示音"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
# 演示数据（真实响应夹具，用于离线演示模式）
if [ -f "$ROOT/Tests/Fixtures/leftTicket_demo.json" ]; then
  cp "$ROOT/Tests/Fixtures/leftTicket_demo.json" "$APP/Contents/Resources/leftTicket_demo.json"
fi
if [ -d "$ROOT/Music" ]; then
  cp "$ROOT/Music"/* "$APP/Contents/Resources/Music/" 2>/dev/null || true
fi

echo "[4/5] 内嵌 Sparkle.framework"
# SwiftPM 只负责链接，不会把 framework 拷进 .app。
# 缺了它 app 启动会直接崩溃（dyld: Library not loaded）。
SPARKLE_FW=$(find "$ROOT/.build" -name "Sparkle.framework" -path "*release*" \
               -maxdepth 5 2>/dev/null | head -1)
if [ -z "$SPARKLE_FW" ]; then
  SPARKLE_FW=$(find "$ROOT/.build/artifacts/sparkle" -name "Sparkle.framework" \
                 -maxdepth 4 2>/dev/null | head -1)
fi
if [ -n "$SPARKLE_FW" ]; then
  mkdir -p "$APP/Contents/Frameworks"
  rm -rf "$APP/Contents/Frameworks/Sparkle.framework"
  cp -R "$SPARKLE_FW" "$APP/Contents/Frameworks/"
  echo "  已内嵌: $(basename "$SPARKLE_FW")"
else
  echo "  ⚠️ 未找到 Sparkle.framework，自动更新将不可用"
fi

echo "[4.5/5] 合并通用二进制（arm64 + x86_64）"
# 只有 arm64 的包在 Intel Mac 上会被直接拒绝启动（"需要 Rosetta" 也不行，
# 因为 Rosetta 只转译 x86_64→arm64，反向不支持）。
# 因此发布版必须同时含两种架构。
if [ "$ARCH" = "universal" ]; then
  X86_BIN="$ROOT/.build-x86/release/BypassMac"
  if [ ! -f "$X86_BIN" ]; then
    echo "  构建 x86_64…"
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository \
      GIT_CONFIG_VALUE_0=all \
      swift build -c release --triple x86_64-apple-macosx13.0 \
        --disable-sandbox --cache-path .build-cache/spm-x86 \
        --scratch-path .build-x86 2>&1 | tail -1
  fi
  if [ -f "$X86_BIN" ]; then
    lipo -create "$APP/Contents/MacOS/BypassMac" "$X86_BIN" \
      -output "$APP/Contents/MacOS/BypassMac.universal" 2>/dev/null \
      && mv "$APP/Contents/MacOS/BypassMac.universal" "$APP/Contents/MacOS/BypassMac" \
      && echo "  已合并: $(lipo -info "$APP/Contents/MacOS/BypassMac" 2>/dev/null \
           | sed 's/.*are: //')"
  else
    echo "  ⚠️ 缺 x86_64 产物，仅含 arm64（Intel Mac 无法运行）"
  fi
elif [ "$ARCH" = "x86_64" ]; then
  echo "  分架构发布：仅 x86_64（Intel）"
else
  echo "  分架构发布：仅 arm64（Apple Silicon）"
fi

echo "[5/5] ad-hoc 签名"
# Sparkle 的 XPC 服务与 AutoUpdate.app 必须逐个签名，
# 否则 --deep 可能漏掉，运行时校验失败。
FW="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$FW" ]; then
  for inner in \
      "$FW/Versions/B/AutoUpdate.app" \
      "$FW/Versions/B/Updater.app" \
      "$FW/Versions/B/XPCServices/Downloader.xpc" \
      "$FW/Versions/B/XPCServices/Installer.xpc"; do
    [ -e "$inner" ] && codesign --force --sign - "$inner" 2>/dev/null || true
  done
  codesign --force --sign - "$FW" 2>/dev/null || true

  # 关键：二进制里的 Sparkle 是 @rpath 引用，而默认 rpath 只有
  # @loader_path（= Contents/MacOS）。framework 放在 Contents/Frameworks，
  # 必须补一条 @executable_path/../Frameworks，否则启动直接
  # dyld: Library not loaded。
  if ! otool -l "$APP/Contents/MacOS/BypassMac" 2>/dev/null \
       | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" \
      "$APP/Contents/MacOS/BypassMac" 2>/dev/null || true
    echo "  已补 rpath: @executable_path/../Frameworks"
  fi
fi
codesign --force --deep --sign - "$APP" 2>&1 | tail -2 || true

echo
echo "✅ 完成: $APP"
du -sh "$APP"
