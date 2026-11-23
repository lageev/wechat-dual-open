# WeChat Dual-Open

macOS 微信双开管理工具，同时提供 **图形界面（GUI）** 和 **命令行（CLI）** 两种用法，几步即可实现微信双开与多开。

## 主要特性

- **一键双开 / 多开**：复制微信副本并分配独立 Bundle ID，同时登录多个账号
- **更新后一键修复**：双开微信直接内置更新，更新后点一下「修复」即可恢复，聊天记录不丢失
- **状态一目了然**：首页常驻显示原版及所有副本的版本号、当前 Bundle ID 与签名状态
- **自定义 Bundle ID**：支持在安装时或对已有副本自由指定、修改 Bundle ID
- **双端配置互通**：GUI 与命令行共用 `~/.wechat-dual.conf`，可随时切换使用

## 快速开始

先下载仓库：

```bash
git clone https://github.com/lageev/wechat-dual-open.git
cd wechat-dual-open
```

### 方式一：图形界面（推荐）

需要 Xcode 命令行工具（未安装时先运行 `xcode-select --install`）：

```bash
./gui/build.sh
open gui/WeChatDual.app
```

> 构建完成后，也可以通过 `./wechat-dual.sh gui` 快速打开。

### 方式二：命令行

```bash
chmod +x wechat-dual.sh
./wechat-dual.sh
```

可选增强：
- **全局命令**：`sudo ln -sf "$(pwd)/wechat-dual.sh" /usr/local/bin/wechat-dual`，之后在任意目录输入 `wechat-dual` 即可启动
- **方向键菜单**：`brew install gum`，安装后自动启用交互式方向键菜单

## 常见使用场景

### 1. 首次双开

点击 **「安装双开」**（命令行选 `1`），默认生成 `wechat2.app` 与 `com.fring.wechat`（支持自定义 Bundle ID），输入管理员密码后即可在启动台打开第二个微信。

### 2. 微信更新后，双开图标打开了原版微信

这是正常现象：双开微信支持直接点「设置 → 检查更新」，更新后系统会把 Bundle ID 覆盖回原版 `com.tencent.xinWeChat`。

只需打开本工具，选中对应副本点击 **「修复」**（命令行选 `2`），重新写入标识符并签名即可恢复使用。

### 3. 指定或修改 Bundle ID

- **安装时指定**：「安装双开」与「进阶更多」均支持直接填写自定义 Bundle ID
- **修改已有副本**：在 GUI 中选中副本点击 **「修改 Bundle ID」**，或在命令行选择 `7) 修改标识`

### 4. 更多实例（进阶多开）

点击 **「进阶更多」**（命令行选 `6`）可安装第 3 个及更多实例（默认命名 `wc1`、`wc2`...，自动避免 Bundle ID 冲突）。

> **提示**：双开（2 个实例）经过长期验证；更多实例仅供学习调试，请自行评估数据与账号风险。

### 5. 卸载与清理

- **卸载双开**：删除对应副本应用并清除配置记录
- **清理残留**：若你手动把双开应用拖进了废纸篓，可用此项一键清除无效配置

## 常见问题

**1. 提示「macOS 拦截了对应用程序的修改」或 `Operation not permitted`？**

macOS 的隐私保护会阻止其他应用修改 `/Applications` 中的应用包。打开 **系统设置 → 隐私与安全性 → App 管理**，添加并开启 `WeChatDual.app`（或你使用的终端 App），然后重开应用再试。

> 注意：每次重新运行 `./gui/build.sh` 编译后签名会变化，需在「App 管理」中移除旧记录并重新添加。

**2. 为什么需要输入管理员密码？**

工具需要复制应用到 `/Applications`、修改应用包内 `Info.plist` 并执行重新签名，这些操作都需要管理员权限。请在真实的终端（Terminal / iTerm2）或 GUI 中运行。

## 实现原理

macOS 通过 `CFBundleIdentifier` 区分不同应用，同一标识符只能运行一个实例。本工具只做三件事：

1. 将 `/Applications/WeChat.app` 复制为新副本（如 `wechat2.app`）
2. 修改副本的 `CFBundleIdentifier` 为独立值（默认 `com.fring.wechat`）
3. 修正权限并执行本地重签名（`codesign --force --deep --sign -`）

## 联系与友链

- 个人主页：[https://me.yayalu.top](https://me.yayalu.top)
- 微信：`hellogeekv`
- 友情链接：[Linux DO](https://linux.do) — 技术爱好者社区
