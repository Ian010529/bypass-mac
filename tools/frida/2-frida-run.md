# 路线 2：Frida 读运行时内存（配置若加密则必需）

## 前提
- VM 已启动，IP 192.168.100.185
- 已确认能 ping 通

## 步骤

### 1. 把 frida-server 传进 VM
在 **VM 内部**（不是 Mac）下载或从共享文件夹复制：
```
frida-server-17.31.0-windows-x86_64.exe
```
我已下载在 Mac 的 `/tmp/fs.exe`，可拖进 VM。

### 2. 在 VM 里以管理员运行
```cmd
cd C:\Users\<你>\Desktop
frida-server.exe
```
保持窗口开着。

### 3. 回到 Mac，验证连通
```bash
/tmp/fridenv/bin/frida-ps -H 192.168.100.185
```
能看到进程列表就通了。

### 4. 启动原版（VM 里正常打开 Bypass）

### 5. 从 Mac 注入
```bash
/tmp/fridenv/bin/frida -H 192.168.100.185 -n Bypass.exe -l hook.js
```

### 6. 在 VM 里操作
- 设置一个定时抢票（例如 3 分钟后）
- 等它触发
- 观察 Mac 终端的输出

## 会看到什么

```
[02:45:01.123] #0001 ⏱ Sleep(ms) 250
[02:45:01.380] #0002 🌐 WinHttpSendRequest()
[02:45:01.630] #0003 ⏱ Sleep(ms) 250
...
```
这就能还原真实的轮询节奏和定时触发时刻。
