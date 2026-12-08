# 发布与自动更新

自动更新由 [Sparkle 2](https://sparkle-project.org) 提供，走 GitHub Pages 上的
`appcast.xml`。

## 为什么 adhoc 签名也能用

Sparkle 用 **EdDSA(ed25519)** 校验更新包，这套签名与 Apple 代码签名相互独立：

| 环节 | adhoc 下可行？ |
|---|---|
| 加载 Sparkle.framework | ✅ 本项目未启用 hardened runtime，library validation 不生效 |
| 校验更新包 EdDSA 签名 | ✅ 与 Apple 签名无关 |
| 下载并安装更新 | ✅ |
| 首次安装 | ❌ 用户需绕过一次 Gatekeeper |
| 后续更新 | ✅ 全自动 |

> 官方文档提到 adhoc 签名的 app **可能**无法加载 Sparkle，但那要求启用
> hardened runtime（`codesign` flags 含 `0x10000`）。当前产物的 flags 只有
> `0x2(adhoc)`，因此不受影响。
>
> **若将来启用 hardened runtime 或公证，必须改成 Developer ID 签名**，
> 否则 Sparkle 会被 library validation 拦下。

## 密钥

- 私钥：本机登录 Keychain（`generate_keys` 生成，**绝不入库**）
- 公钥：`Info.plist` 的 `SUPublicEDKey`
- 生成方式：`.build/artifacts/sparkle/Sparkle/bin/generate_keys`

备份私钥（换机后否则无法签新版本）：

```bash
# 导出（会提示输入密码保护）
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle_private.key
# 新机导入
.build/artifacts/sparkle/Sparkle/bin/generate_keys -f sparkle_private.key
```

## 分架构发布（arm64 / x86_64）

**两个架构必须分开打包、各自独立 appcast。**
如果共用一个 feed，Intel 用户会收到 arm64-only 的更新包，
更新后 App 直接无法启动。

| 架构 | 构建 | 更新源 |
|---|---|---|
| Apple Silicon | `build_app.sh release arm64` | `appcast-arm64.xml` |
| Intel | `build_app.sh release x86_64` | `appcast-x86_64.xml` |
| 通用（本机自用） | `build_app.sh release` | `appcast.xml` |

`Info.plist` 的 `SUFeedURL` 由 `ARCH` 自动切换，无需手改。

## 发布流程

```bash
# 1. 改版本号
echo "1.0.1" > VERSION

# 2. 两个架构分别构建 + 打包签名
BUILD_NUMBER=$(date +%Y%m%d%H%M)
Scripts/build_app.sh release arm64   && Scripts/make_appcast.sh arm64
Scripts/build_app.sh release x86_64  && Scripts/make_appcast.sh x86_64

# 3. 安全检查（每个架构都要过）
Scripts/verify_release.sh

# 4. 推到 gh-pages，根目录需含：
#      index.html
#      appcast-arm64.xml     BypassMac-<ver>-arm64.zip
#      appcast-x86_64.xml    BypassMac-<ver>-x86_64.zip

# 5. 建两个 GitHub Release 并上传对应 zip
#      v<ver>-arm64 / v<ver>-x86_64
```

## 本地验证 x86_64

交叉编译只能证明「能编译」，不能证明「能运行」。
本机装 Rosetta 后可以实测：

```bash
softwareupdate --install-rosetta --agree-to-license
Scripts/build_app.sh release x86_64
open build/BypassMac.app     # 窗口能出现才算通过
```

## 线上校验（发布后必做）

```bash
Scripts/verify_live.sh
```

检查：两个 appcast 可达、指向的 zip 存在、有 EdDSA 签名、
下载页含架构选择、页面所有链接无死链。

### ⚠️ 一个踩过的坑

推送 gh-pages 时**不要**用本地的 `origin/gh-pages` 引用去重建分支：

```bash
# 错：origin/gh-pages 可能是陈旧的（上次 force push 后没 fetch）
git archive origin/gh-pages | tar -x -C "$TMP"

# 对：从本地 build/appcast/ 重新组装全部文件
cp build/appcast/*.xml build/appcast/*.zip "$TMP/"
```

曾经因为这样重建，把分架构的 appcast 和 zip 全覆盖掉了，
下载页链接指向已删除的文件——页面能打开，但下载和自动更新全坏。
`verify_live.sh` 就是为了拦住这种情况。

## 更新检测自测

```bash
BYPASS_SPARKLE_DEBUG=1 BYPASS_SPARKLE_CHECK=1 \
  build/BypassMac.app/Contents/MacOS/BypassMac
# 期望输出: [sparkle] FOUND update: 1.0.1 build ...
```


## GitHub Pages 设置

仓库 `Settings → Pages`：

- Source: `Deploy from a branch`
- Branch: `gh-pages` / `/ (root)`

最终地址（与 `Info.plist` 的 `SUFeedURL` 对应）：

```
https://ian010529.github.io/bypass-mac/appcast.xml
```

## 首次安装说明（给用户）

没有 Developer ID 签名，Gatekeeper 会拦一次：

```bash
xattr -d com.apple.quarantine /Applications/BypassMac.app
```

或者：右键 app → 打开 → 在弹窗里点「打开」。

**装好之后的所有更新都不再需要这一步。**

## 验证更新是否工作

1. 把 appcast 里的版本改成比当前低，观察是否提示「已是最新」
2. 或者故意改高版本号，确认能弹出更新窗口

Sparkle 的日志可用 `log stream --predicate 'subsystem == "org.sparkle-project.Sparkle"'` 查看。
