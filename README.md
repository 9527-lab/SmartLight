# 💡 SmartLight

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue?logo=apple" alt="macOS">
  <img src="https://img.shields.io/badge/Swift-5.10-orange?logo=swift" alt="Swift">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="License">
</p>

一款轻量级 macOS 菜单栏工具，根据屏幕锁定 / 解锁状态自动控制米家智能显示器挂灯。

> 🔒 锁屏自动关灯 → 🔓 解锁自动开灯 — 全程无需手动操作。

## ✨ 功能特性

- 🔒 **锁屏关灯**：检测 macOS 屏幕锁定事件，可配置延时后自动关闭挂灯
- 🔓 **解锁开灯**：密码解锁后自动取消关灯任务并重新开灯
- ⏱️ **可配置延时**：关灯前等待 5–120 秒，避免短暂离开误关
- 📋 **菜单栏驻留**：轻量级状态栏图标，不占 Dock 位，随时访问
- 📱 **米家扫码登录**：内置 QR 码扫码登录，安全获取米家设备控制权限
- 🖥️ **多事件监听**：同时响应锁屏、解锁、显示器休眠、系统休眠等事件

## 📦 安装

### 直接下载

从 [Releases](../../releases) 下载 `SmartLight.app`，拖入 `/Applications` 即可。

首次启动时需在 **系统设置 → 隐私与安全性** 中允许通知权限（用于登录过期提醒）。

### 源码编译

```bash
# 1. 编译 Python 桥接层
cd LightBridge
pip install -r requirements.txt
pyinstaller --onefile --name smartlight-bridge --distpath . smartlight_cli.py
rm -rf build *.spec
cd ..

# 2. 编译 Swift 并打包 .app
make package
open .build/SmartLight.app
```

日常开发使用 `make build` 或 `make run`，自动处理二进制复制。

| 要求 | 版本 |
|---|---|
| macOS | 14.0 (Sonoma) 或更高 |
| Swift | 5.10 |
| Python（仅编译桥接层） | 3.11+ |

## 🚀 使用说明

1. 启动后菜单栏出现 💡 图标，点击打开菜单
2. 点击 **Configure…** 打开设置窗口
3. 点击 **Login** 扫码登录米家账号
4. 在设备列表中选择你的挂灯，点击 **Save**
5. 勾选 **Enable listener** 启用自动控制

之后每次锁屏，挂灯会在设定延时后自动关闭；解锁时自动取消并重新开灯。

## ⚙️ 配置选项

| 选项 | 默认值 | 说明 |
|---|---|---|
| Enable listener | 关闭 | 启用 / 停用自动控制 |
| Close delay | 30 秒 | 锁屏后等待多久关灯（5 / 10 / 30 / 60 / 120 秒） |

> 未登录米家账号或未选择设备时，**Enable listener** 为灰色不可选状态。
> 登录过期时系统会弹出通知并自动停用监听。

## 📁 目录结构

```
SmartLight/
├── Sources/SmartLight/          # Swift 源码（macOS 菜单栏应用）
│   ├── main.swift               # 入口 + 菜单 + 状态管理
│   ├── BridgeClient.swift       # 调用 smartlight-bridge 可执行文件
│   ├── SmartLightController.swift # 锁屏 / 解锁事件监听与调度
│   ├── LightController.swift    # 灯光控制协议与实现
│   ├── ConfigurationWindowController.swift # 设置窗口 UI
│   ├── AppSettings.swift        # UserDefaults 配置持久化
│   └── Resources/               # SPM 资源（smartlight-bridge）
├── LightBridge/                 # Python 桥接层
│   ├── smartlight_cli.py        # CLI 入口
│   ├── smartlight_bridge/cli.py # 命令实现（status / login / on / off …）
│   └── smartlight-bridge        # PyInstaller 编译产物（需手动构建）
├── Scripts/
│   ├── package-app.sh           # 打包 .app 脚本
│   └── copy-bridge.sh           # 复制桥接二进制到 SPM 资源目录
└── Package.swift                # Swift Package Manager 清单
```

## 🛠 技术架构

```
macOS 锁屏通知
    │
    ▼
SmartLightController (Swift)
    │ 延时调度
    ▼
BridgeLightController (Swift)
    │
    ▼
smartlight-bridge (PyInstaller 可执行文件)
    │ JSON over stdout
    ▼
mijiaAPI (Python) ──▶ 小米云端 API ──▶ 挂灯设备
```

Swift 层负责 macOS 事件监听和 UI；Python 层封装米家 API。两者通过 PyInstaller 编译的独立可执行文件通信（stdin/stdout JSON），无需在用户机器上安装 Python 环境。

## 🐛 已知限制

- 仅支持 **米家智能显示器挂灯 1S**（`yeelink.light.lamp22`），其他型号需自行适配设备信息
- 依赖 `home.miot-spec.com` 获取设备规格（首次选择设备时联网，之后缓存）
- 通知权限需手动在系统设置中开启

## 🤝 贡献

欢迎提交 Issue 和 Pull Request。

1. Fork 本仓库
2. 创建功能分支：`git checkout -b feat/your-feature`
3. 提交更改：`git commit -m "feat: add your feature"`
4. 推送并创建 PR

## 📄 许可

[MIT](LICENSE) © 2025

## 🙏 致谢

- [mijiaAPI](https://github.com/Do1e/mijia-api) — Python 米家 API 封装库
- [miot-spec](https://home.miot-spec.com/) — 小米 IoT 设备规格文档
