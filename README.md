# ClaudeCow

> macOS 菜单栏里的 Claude Code 会话面板：查看活跃/已完成会话、跳回终端、恢复会话，并展示今日 Token 用量。

<p align="center">
  <img src="docs/images/bubble.png" width="96" alt="ClaudeCow 气泡">
  <img src="docs/images/dashboard.png" width="320" alt="ClaudeCow 仪表盘">
</p>

[English](README.en.md) · [MIT License](LICENSE) · [最新 Release](https://github.com/BoYiZhang/claude-cow/releases/latest)

## 为什么用它

Claude Code 的会话散落在多个终端窗口和标签里：找会话靠记忆，恢复要翻历史，用量也不直观。ClaudeCow 用一个常驻菜单栏面板把会话集中起来。

## 演示

![ClaudeCow 动画演示](docs/images/demo.gif)

## 功能

- **会话面板**：活跃 / 已完成、项目分组、置顶、重命名、手动完成。
- **终端集成**：支持 iTerm2 与 Terminal.app；双击活跃会话聚焦标签页，双击已完成会话在新窗口执行 `claude --resume`。
- **今日 Token**：按计费口径展示 `in / out / total` 与缓存命中率，数据来自本地 transcript。
- **本地优先**：不联网、不上传会话；所有状态保存在本机。

## 支持的终端

| 终端 | 会话识别 | 双击聚焦 | 完成恢复 | 首次回填 |
| --- | --- | --- | --- | --- |
| iTerm2 | ✅ | ✅ | ✅ | ✅ |
| Terminal.app | ✅ | ✅ | ✅ | ✅ |
| Warp / VS Code 等 | ✅（Hook） | — | — | 仅进程存活判断 |

未适配终端仍会出现在面板中，但只能按 `claude` 进程存活判断；双击不会聚焦或恢复。

## 快速开始

1. 安装 ClaudeCow（见下方）。
2. 打开 App；首次聚焦/恢复时允许控制 iTerm2 / Terminal.app。
3. 在 iTerm2 或 Terminal 中运行 `claude`，气泡显示活跃会话数。
4. 点气泡打开仪表盘：
   - 双击活跃会话：跳到对应终端标签；
   - 双击已完成会话：新窗口恢复；
   - 关闭终端标签：会话自动完成。
5. 仪表盘底部查看今日 Token。

## 安装

### 下载 Release（推荐）

打开[最新 Release](https://github.com/BoYiZhang/claude-cow/releases/latest)，按芯片选择：

| 芯片 | 下载 |
| --- | --- |
| Apple Silicon（M1–M4） | `ClaudeCow-v1.0.0-arm64.zip` |
| Intel | `ClaudeCow-v1.0.0-x86_64.zip` |
| 不确定 | `ClaudeCow-v1.0.0-universal.zip` |

1. 解压后把 `ClaudeCow.app` 放到 `~/Applications`。
2. 打开 App，在「设置 → 行为」中开启「Hook 采集」和「开机启动」。
3. 按系统提示允许控制 iTerm2 / Terminal.app。

> Release 使用 ad-hoc 签名；如果 macOS 拦截，右键 App → 打开，或从源码构建。

### 从源码

```bash
swift build
swift test
bash scripts/build-app.sh
bash scripts/install.sh
```

`install.sh` 会复制 App、安装 Hook、注册 LaunchAgent 并启动。
校验：`bash scripts/verify.sh`。
卸载：`bash scripts/uninstall.sh`（加 `--purge` 同时删除本地数据）。

## 界面

| 区域 | 说明 |
| --- | --- |
| 气泡 | 菜单栏常驻，显示活跃会话数 |
| 仪表盘 | 活跃/已完成列表、项目分组、置顶/重命名/手动完成 |
| 底部 Token | `Token   in … · out … · total … · cache …%` |
| 设置 | 外观、面板行为、默认模型、Hook 采集、日志、数据目录 |
| 日志 | 运行与 Hook 诊断日志；不记录 prompt 原文 |

![ClaudeCow 仪表盘](docs/images/dashboard.png)

## 今日 Token

| 字段 | 含义 |
| --- | --- |
| `in` | `input_tokens`，未命中缓存的输入 |
| `out` | `output_tokens` |
| `total` | in + out + cache 写 + cache 读 |
| `cache` | `cache_read_input_tokens / (in + cache 写 + cache 读)` |

- 不区分模型、不显示金额；四类 token 可直接套各自单价估算成本。
- 数据来源：本地时区当天 `~/.claude/projects/**/*.jsonl`；启动与每 60 秒刷新。
- 可用 `CLAUDE_CONFIG_DIR` 覆盖 transcript 根目录。

## 隐私与安全

- 全部本地处理，不联网、不上传会话或 Token。
- 数据目录：`~/Library/Application Support/ClaudeCow`（`sessions.json`、`preferences.json`、`logs/`）。
- 自动化权限由 macOS TCC 管理，可在「系统设置 → 隐私与安全性 → 自动化」随时撤销。
- 日志不记录 prompt 原文。

## 故障排查

| 现象 | 处理 |
| --- | --- |
| Hook 未安装 | 设置 → 行为 → 开启「Hook 采集」；或源码执行 `bash scripts/install.sh` |
| 双击无反应 / 权限提示 | 系统设置 → 隐私与安全性 → 自动化，允许 iTerm2 / Terminal |
| 会话不出现 | 确认终端受支持、Hook 已安装、`claude` 正在运行；查看日志 |
| Token 为 0 | 确认今天有 Claude Code 会话、transcript 存在；检查 `CLAUDE_CONFIG_DIR` |
| 需要诊断 | 查看 `~/Library/Application Support/ClaudeCow/logs/`；源码可执行 `bash scripts/verify.sh` |

## Claude Code 插件（可选）

插件只负责 Hook；GUI App 仍需安装：

```text
/plugin marketplace add BoYiZhang/claude-cow
/plugin install claudecow@claudecow
```

> 如果已经在 App 设置里开启「Hook 采集」，不要再启用插件 Hook，避免重复事件。

## 开发

```bash
swift build
swift test
bash scripts/build-app.sh        # universal2 app
bash scripts/build-archives.sh   # universal / x86_64 / arm64 zip
```

- 源码：`Sources/ClaudeCow`（AppKit / SwiftUI）、`Sources/ClaudeCowCore`（会话、终端、Token）。
- 测试：`Tests/ClaudeCowCoreTests`。
- 只有 Command Line Tools 时，`swift test` 需要完整 Xcode 的 Swift 工具链，或额外指定 Testing 框架路径。
- 插件目录：`plugins/claudecow`。

## License

MIT，见 [LICENSE](LICENSE)。
