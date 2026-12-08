#!/bin/bash
# 生成/更新 Sparkle appcast.xml。
#
# 用法:
#   Scripts/make_appcast.sh                    # 用 build/ 下现成的 zip
#   Scripts/make_appcast.sh --zip path.zip     # 指定 zip
#
# 流程:
#   1. 打包 .app 为 zip（Sparkle 要求 zip 内含 .app）
#   2. 用 Keychain 里的 EdDSA 私钥签名
#   3. 生成 appcast.xml（含 version/build/最小系统版本）
#
# 私钥不出本机：generate_keys 把它存在登录 Keychain，
# sign_update 从这里读取，仓库里只有公钥。

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/BypassMac.app"
OUT="$ROOT/build/appcast"
SPARKLE_BIN="$ROOT/.build/artifacts/sparkle/Sparkle/bin"

# ARCH: arm64 | x86_64 | universal
ARCH=${1:-${ARCH:-universal}}
case "$ARCH" in
  arm64)  FEED_NAME="appcast-arm64.xml";  SUFFIX="-arm64" ;;
  x86_64) FEED_NAME="appcast-x86_64.xml"; SUFFIX="-x86_64" ;;
  *)      FEED_NAME="appcast.xml";        SUFFIX="" ;;
esac

VERSION=$(cat "$ROOT/VERSION" 2>/dev/null | tr -d '\n ' || echo "0.0.0")
[ -z "$VERSION" ] && VERSION="0.0.0"
BUILD=${BUILD_NUMBER:-$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist" 2>/dev/null || date +%Y%m%d%H%M)}

ZIP=""
if [ "${1:-}" = "--zip" ] && [ -n "${2:-}" ]; then
  ZIP="$2"
else
  mkdir -p "$OUT"
  ZIP="$OUT/BypassMac-$VERSION$SUFFIX.zip"
  echo "打包 $APP → $ZIP"
  # --keepParent 让 zip 内含 BypassMac.app 这一层，Sparkle 需要
  rm -f "$ZIP"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
fi

if [ ! -f "$ZIP" ]; then
  echo "❌ 找不到 zip: $ZIP"
  exit 1
fi

SIGN_TOOL="$SPARKLE_BIN/sign_update"
if [ ! -x "$SIGN_TOOL" ]; then
  echo "❌ 缺少 sign_update: $SIGN_TOOL"
  echo "   先执行 swift package resolve 下载 Sparkle 工具"
  exit 1
fi

echo "签名（EdDSA，私钥来自 Keychain）…"
# sign_update 输出形如: sparkle:edSignature="..." length="12345"
SIG_LINE=$("$SIGN_TOOL" "$ZIP")
echo "  $SIG_LINE"

LENGTH=$(echo "$SIG_LINE" | sed -n 's/.*length="\([0-9]*\)".*/\1/p')
EDSIG=$(echo "$SIG_LINE" | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')

if [ -z "$EDSIG" ]; then
  echo "❌ 未拿到签名，检查 Keychain 里是否有 EdDSA 私钥"
  exit 1
fi

PUBDATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
MIN_OS=$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist" 2>/dev/null || echo "13.0")
ZIPNAME=$(basename "$ZIP")

cat > "$OUT/$FEED_NAME" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>分流抢票 Mac</title>
    <link>https://ian010529.github.io/bypass-mac/${FEED_NAME}</link>
    <description>分流抢票 macOS 版更新</description>
    <language>zh-CN</language>
    <item>
      <title>Version ${VERSION} (${ARCH})</title>
      <pubDate>${PUBDATE}</pubDate>
      <sparkle:version>${BUILD}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${MIN_OS}</sparkle:minimumSystemVersion>
      <enclosure
        url="https://ian010529.github.io/bypass-mac/${ZIPNAME}"
        sparkle:edSignature="${EDSIG}"
        length="${LENGTH}"
        type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

echo
echo "✅ 生成: $OUT/$FEED_NAME  (架构: $ARCH)"
echo "   zip:    $ZIP ($LENGTH 字节)"
echo "   version ${VERSION} (build ${BUILD})"
echo
echo "发布步骤:"
echo "  1. 把 $ZIP 和 $OUT/appcast.xml 推到 GitHub Pages 分支"
echo "  2. 确认可访问: https://ian010529.github.io/bypass-mac/${FEED_NAME}"
