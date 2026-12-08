#!/bin/bash
# 自动定位 VM 并测试 frida 连通性
# 用法: ./reconnect.sh [期望IP]

EXPECT="${1:-192.168.100.185}"
VM_MAC="fe:8c:55:56:e0:23"

echo "═══ 1. 主机网络 ═══"
HOST_IP=$(ipconfig getifaddr en0 2>/dev/null)
echo "  主机 IP: ${HOST_IP:-未获取}"
[ -z "$HOST_IP" ] && { echo "  ❌ en0 无 IP，检查 Wi-Fi/网线"; exit 1; }
SUBNET=$(echo "$HOST_IP" | cut -d. -f1-3)
echo "  网段: $SUBNET.0/24"

echo
echo "═══ 2. 优先查期望 IP ═══"
if ping -c 2 -W 1000 "$EXPECT" >/dev/null 2>&1; then
  echo "  ✅ $EXPECT 可达"
  TARGET="$EXPECT"
else
  echo "  ⚠️  $EXPECT 不通（Windows 可能屏蔽 ICMP），继续找"

  echo
  echo "═══ 3. 扫 ARP 表找 VM MAC ═══"
  FOUND=$(arp -an 2>/dev/null | grep -i "$VM_MAC" | grep -oE '192\.168\.[0-9]+\.[0-9]+' | head -1)
  if [ -n "$FOUND" ]; then
    echo "  ✅ MAC 匹配 → $FOUND"
    TARGET="$FOUND"
  else
    echo "  ⚠️  ARP 表无此 MAC，触发 ARP 填充…"
    for i in $(seq 2 254); do
      (ping -c 1 -W 150 "$SUBNET.$i" >/dev/null 2>&1) &
    done
    wait
    FOUND=$(arp -an 2>/dev/null | grep -i "$VM_MAC" | grep -oE '192\.168\.[0-9]+\.[0-9]+' | head -1)
    if [ -n "$FOUND" ]; then
      echo "  ✅ MAC 匹配 → $FOUND"
      TARGET="$FOUND"
    else
      echo "  ⚠️  仍未找到 VM MAC"
    fi
  fi
fi

echo
echo "═══ 4. frida-server 端口检查 ═══"
check_frida() {
  local ip=$1
  if nc -z -w 2 "$ip" 27042 2>/dev/null; then
    echo "  ✅ $ip:27042 开放"
    return 0
  fi
  return 1
}

if [ -n "$TARGET" ] && check_frida "$TARGET"; then
  echo
  echo "═══ 5. 列出进程 ═══"
  /tmp/fridenv/bin/frida-ps -H "$TARGET" 2>&1 | head -20
  echo
  echo "✅ 连接成功：$TARGET"
  echo "下一步："
  echo "  /tmp/fridenv/bin/frida -H $TARGET -n Bypass.exe -l hook.js"
  exit 0
fi

# 全段扫 27042
echo "  期望 IP 无 frida，扫描全网段…"
FOUND_FRIDA=""
for i in $(seq 2 254); do
  (nc -z -w 1 "$SUBNET.$i" 27042 2>/dev/null && echo "$SUBNET.$i" >> /tmp/frida_hosts.txt) &
done
wait
if [ -f /tmp/frida_hosts.txt ] && [ -s /tmp/frida_hosts.txt ]; then
  FOUND_FRIDA=$(head -1 /tmp/frida_hosts.txt)
  rm -f /tmp/frida_hosts.txt
  echo "  ✅ 找到 frida-server: $FOUND_FRIDA"
  /tmp/fridenv/bin/frida-ps -H "$FOUND_FRIDA" 2>&1 | head -20
  exit 0
fi

echo "  ❌ 全网段未找到 frida-server"
echo
echo "请在 VM 里确认："
echo "  1. frida-server.exe 已以管理员身份运行"
echo "  2. Windows 防火墙允许 27042 入站"
echo "  3. VM 网络模式为「桥接 en0」且已联网"
exit 1
