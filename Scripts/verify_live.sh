#!/bin/bash
# 校验线上发布内容。
#
# 为什么需要：曾经因为用了陈旧的 origin/gh-pages 引用重建分支，
# 把分架构的 appcast 和 zip 覆盖掉，同时下载页链接指向了已删除的文件。
# 那次是「页面能打开、但下载和更新都坏了」，靠肉眼很难发现。
#
# 这个脚本把「线上必须有什么」变成可自动验证的断言。

set -u
BASE="https://ian010529.github.io/bypass-mac"
VERSION=$(cat "$(dirname "$0")/../VERSION" 2>/dev/null | tr -d '\n ' || echo "")

fail=0
check_url() {
  local label="$1" url="$2"
  local code
  code=$(curl -s -m 30 -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || echo "000")
  if [ "$code" = "200" ]; then
    printf "  ✅ %-34s %s\n" "$label" "$code"
  else
    printf "  ❌ %-34s %s\n" "$label" "$code"
    fail=1
  fi
}

echo "线上校验: $BASE"
echo

# ── 必须存在的文件 ──
check_url "下载页"            "$BASE/"
check_url "arm64 更新源"      "$BASE/appcast-arm64.xml"
check_url "x86_64 更新源"     "$BASE/appcast-x86_64.xml"

if [ -n "$VERSION" ]; then
  check_url "arm64 包 v$VERSION"  "$BASE/BypassMac-$VERSION-arm64.zip"
  check_url "x86_64 包 v$VERSION" "$BASE/BypassMac-$VERSION-x86_64.zip"
fi

# ── appcast 必须指向存在的 zip ──
echo
for a in arm64 x86_64; do
  f="/tmp/_ac_$a.xml"
  curl -s -m 30 "$BASE/appcast-$a.xml" -o "$f" 2>/dev/null
  if [ ! -s "$f" ]; then
    printf "  ❌ %-34s 拉取失败\n" "appcast-$a 内容"
    fail=1
    continue
  fi

  url=$(sed -n 's/.*url="\([^"]*\)".*/\1/p' "$f" | head -1)
  sig=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$f" | head -1)
  ver=$(sed -n 's/.*sparkle:shortVersionString>\([^<]*\)<.*/\1/p' "$f" | head -1)

  if [ -n "$url" ]; then
    check_url "appcast-$a 指向的包" "$url"
  else
    printf "  ❌ %-34s 无 enclosure\n" "appcast-$a enclosure"
    fail=1
  fi

  if [ -n "$sig" ]; then
    printf "  ✅ %-34s 有 EdDSA 签名\n" "appcast-$a"
  else
    printf "  ❌ %-34s 缺 EdDSA 签名\n" "appcast-$a"
    fail=1
  fi

  printf "     版本: %s\n" "${ver:-?}"
done

# ── 下载页里的链接不能有死链 ──
echo
curl -s -m 30 "$BASE/" -o /tmp/_index.html 2>/dev/null
if grep -q "card-arm" /tmp/_index.html 2>/dev/null; then
  printf "  ✅ %-34s 含架构选择\n" "下载页内容"
else
  printf "  ❌ %-34s 页面退化成最简版\n" "下载页内容"
  fail=1
fi

python3 - "$BASE" <<'PY' || fail=1
import re, sys, urllib.request
base = sys.argv[1]
html = open("/tmp/_index.html", encoding="utf-8").read()
bad = 0
for h in sorted(set(re.findall(r'href="([^"]+)"', html))):
    url = h if h.startswith("http") else base + "/" + h
    try:
        req = urllib.request.Request(url, method="HEAD")
        with urllib.request.urlopen(req, timeout=25) as r:
            pass
    except Exception:
        print(f"  ❌ 死链: {h}")
        bad += 1
print(f"  {'✅' if bad == 0 else '❌'} {'下载页链接':<34} {bad} 个死链")
sys.exit(1 if bad else 0)
PY

echo
if [ "$fail" -ne 0 ]; then
  echo "❌ 线上校验未通过"
  exit 1
fi
echo "✅ 线上校验通过"
