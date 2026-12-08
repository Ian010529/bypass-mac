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

## 发布流程

```bash
# 1. 改版本号
echo "1.0.1" > VERSION

# 2. 构建（会内嵌 Sparkle 并补 rpath）
Scripts/build_app.sh release

# 3. 安全检查（必须通过）
Scripts/verify_release.sh

# 4. 打包 + EdDSA 签名 + 生成 appcast
Scripts/make_appcast.sh
# 产物: build/appcast/BypassMac-1.0.1.zip
#       build/appcast/appcast.xml

# 5. 推到 GitHub Pages
#    gh-pages 分支根目录需包含:
#      appcast.xml
#      BypassMac-1.0.1.zip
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
