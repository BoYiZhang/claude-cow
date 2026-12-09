# Claude Cow — Claude Code 终端便签管理器（实现定稿）

> 状态：已实现、已安装并在运行（macOS，universal2）。
> 最后更新：2026-12-09
> 代码位置：`/workspace/claude-cow`
> 安装位置：`~/Applications/ClaudeCow.app`
> 验证快照：89 项 Core 测试全绿；`scripts/verify.sh` 13/13。

---

## 1. 背景与目标

用户同时开大量 iTerm2 标签运行 Claude Code，窗口一多就记不清每个在做什么，关掉窗口上下文即丢失。Claude Cow 提供：

- 默认一颗 Clawd 悬浮气泡球，点击展开暖/冷色便签面板
- 自动登记 iTerm2 中的 Claude Code 会话，窗口未关闭即保持活跃
- 双击/恢复按钮切回现有标签，或新开窗口执行 `claude --resume`
- 已完成区展示最近 7 天全部对话，按天分组
- 颜色、字体、默认模型可配置；开机自启；崩溃后自动拉起
- 滚动日志、实时日志查看器

## 2. 最终决策

| 决策点 | 结论 |
|---|---|
| 平台 / 架构 | 仅 macOS；SwiftUI + AppKit，SwiftPM 构建，手写 `.app` 组装 |
| 芯片 | universal2：x86_64 + arm64 |
| 默认形态 | 56×56 Clawd 悬浮气泡；始终置顶、可拖动；角标显示活跃数 |
| 气泡 / 应用 / 菜单栏图标 | 全部为 Clawd（Claude Code 官方像素吉祥物）；应用图标为薄荷绿底 + Clawd；菜单栏为 Clawd 模板剪影 |
| 默认配色 | 薄荷绿：背景 `#E6F4EC`、文字 `#254237`、强调 `#4E9E7E`；可切换 5 套预设 / 自定义 / 透明度 / 字体 |
| 列表形态 | 单一扁平列表，无分组标题、无项目 chip；标题可换行完整显示 |
| 时间展示 | 第二行右侧英文缩写 `31m ago` / `3h ago` / `2d ago`；悬停显示完整中文时间 |
| 模型展示 | 模型胶囊在路径前；无模型或 `<synthetic>` 时不显示胶囊 |
| 路径展示 | 第二行路径前省略（保留项目名），自定义 hover 浮层显示完整路径 |
| 完成语义 | **窗口未关闭即活跃**；只有 iTerm 会话/窗口关闭（连续两次检测不到）才自动完成；不再提供手动完成按钮 |
| 置顶 | 活跃记录可置顶；置顶状态跨重启保留；置顶的已完成记录不参与归档；完成行不显示置顶图标 |
| 恢复 | 新开 iTerm 窗口，先 `cd` 到原路径，再按会话模型设置 7 个环境变量并执行 `claude --resume <sid> --model <model>` |
| 模型缺失 | 恢复时使用可配置默认模型，默认 `deepseek-v4-flash[1m]` |
| 历史 | 启动时 + 每 10 分钟导入最近 7 天全部 transcript；完成区按天分组 |
| 启动 | LaunchAgent `RunAtLoad=true`；`KeepAlive.SuccessfulExit=false` 崩溃自动拉起 |
| 日志 | 默认保留 7 天 / 总量 1GB，均可配置；App 内实时滚动查看 |
| Hook | 默认安装 SessionStart/SessionEnd，可备份、可卸载、设置页可关闭 |

## 3. 环境事实

- macOS 26.7.3，x86_64 主机；Command Line Tools（SDK 26.5），Swift 6.3
- iTerm2 3.7.9：`session.id`（GUID）、`session.tty`、`select`、`create window with default profile`、`write text`
- Claude Code 2.1.340：支持 `SessionStart` / `SessionEnd` Hook
- `~/.claude` 为符号链接；transcript 位于 `~/.claude/projects/<slug>/<session-id>.jsonl`
- 本机无代码签名身份，App 使用 ad-hoc 签名

## 4. 架构

```
iTerm2 标签里的 claude
   │ SessionStart / SessionEnd (stdin JSON + env + 父进程链)
   ▼
~/.claude/hooks/claude-cow-hook.py
   └─ 原子写入事件文件 → ~/Library/Application Support/ClaudeCow/spool/
                                      │ DispatchSource
                                      ▼
                    ┌──────────────────────────────────┐
                    │ ClaudeCow.app                    │
                    │  SessionStore / LivenessMonitor  │
                    │  BackfillService（运行中会话）    │
                    │  HistoryImporter（近 7 天历史）   │
                    │  TranscriptReader / Logger       │
                    │  Bubble + Dashboard NSPanel      │
                    └───────┬──────────────────┬───────┘
                            │                  │
              osascript ◀───┘                  └─▶ sessions.json（唯一写者）
                聚焦 / 新建窗口 resume
```

可测逻辑全部在 `ClaudeCowCore`（纯 Foundation）；App target 只负责窗口、菜单、权限和 UI。

## 5. 数据模型

### 5.1 SessionRecord

```swift
struct SessionRecord {
    var id: String                  // sessionId，或历史/兜底 id
    var sessionId: String?
    var transcriptPath: String?
    var itermUUID: String?
    var itermSessionKey: String?
    var tty: String?
    var claudePID: Int32?
    var claudeStart: String?        // ps lstart，防 PID 复用
    var cwd: String?
    var groupKey: String?           // git:/path、dir:/path、user:X
    var groupTitle: String?
    var autoTitle: String?          // transcript ai-title
    var titleOverride: String?
    var lastPrompt: String?
    var model: String?              // 进程 --model / hook env / transcript
    var backfillConfidence: Double?
    var createdAt, openedAt, lastActivityAt: Date
    var closedAt: Date?
    var status: SessionStatus       // active / done
    var closeReason: CloseReason?   // sessionEnd / windowClosed / processExited / manual
    var pinned: Bool
    var manuallyDone: Bool
    var source: RecordSource        // hook / backfill / resumed
    var lastEventAtMs: Int64
    var missingTicks: Int
    var resumeCount: Int
    var sessionEndedAt: Date?       // 收到 SessionEnd 但窗口仍在
}
```

派生：标题优先级 `titleOverride > autoTitle > lastPrompt 首行 > cwd 目录名`；可恢复 = `sessionId` 非空且 transcript 文件存在。

### 5.2 Preferences

```swift
struct Preferences {
    var themePreset: String         // 默认 mint
    var backgroundColorHex: String  // #E6F4EC
    var textColorHex: String        // #254237
    var accentColorHex: String      // #4E9E7E
    var opacity: Double
    var fontFamily: String?
    var fontSize: Double
    var panelDefaultPinned: Bool
    var closeOnOutsideClick: Bool
    var launchAtLogin: Bool
    var defaultModel: String?       // nil 时使用 fallbackModel
    var logLevel: LogLevel
    var logRetentionDays: Int       // 默认 7
    var logMaxTotalSizeMB: Int      // 默认 1024
}
// fallbackModel = "deepseek-v4-flash[1m]"
```

### 5.3 持久化

- `~/Library/Application Support/ClaudeCow/sessions.json`：原子写 + `.bak`；损坏文件改名并从 `.bak` 恢复
- done 超过 2000 条归档到 `sessions-archive.jsonl`；**置顶的 done 记录永不归档**
- `preferences.json`、`logs/`、`spool/`、`claudecow.lock`
- 置顶、标题、分类、手动字段均随记录持久化，重启/崩溃后恢复

## 6. 模块设计

### 6.1 Hook 采集

只注册 `SessionStart` / `SessionEnd`，`matcher: "*"`，timeout 5s。

- stdin：`session_id`、`transcript_path`、`cwd`、`hook_event_name`、`source` / `reason`
- env：`ITERM_SESSION_ID`、`TERM_SESSION_ID`、`TERM_PROGRAM`、`ANTHROPIC_MODEL`
- pid/tty：`$PPID` 可能是 shell，`ps` 向上最多 6 层找 claude
- 事件原子写入 spool，目录 0700、文件 0600
- 铁律：绝不写 stdout、异常一律 `exit 0`、<100ms、不读 transcript、不联网

### 6.2 Hook 安装 / 合并

- `tools/hook_manager.py`：`install / uninstall / status / --dry-run`
- 只追加带 `claude-cow-hook.py` 标记的 SessionStart / SessionEnd 组
- 先备份到 `~/.claude/.claudecow/backups/`，原文件其他 hooks 保持不变
- 幂等；安装锁 `flock`；卸载只删除本 App 条目

### 6.3 发现与回填

**运行中会话回填（每 60 秒）**

1. iTerm2 快照：一次 AppleScript 遍历 window/tab/session，输出 `uuid<TAB>tty<TAB>name`
   - 分隔符必须用 `character id 9`，不能用裸 `tab`（会被 iTerm2 的 `tab` 类抢占）
2. `ps -axo pid=,ppid=,tty=,lstart=,command=`，强制 `LC_ALL=C`（避免中文本地化导致 `lstart` 解析失败）
3. `lsof` 取 cwd、`ps eww` 取 `ITERM_SESSION_ID`
4. 进程命令行的 `--model` 优先作为记录模型；否则 transcript `message.model`
5. 按 iTerm name / aiTitle / lastPrompt / mtime 打分匹配 transcript
6. 活跃保护：不会把已有活跃记录写成完成

**性能修复**：`ProcessRunner` 并发读取 stdout/stderr，避免 `ps` 157KB 输出堵塞管道导致超时。

### 6.4 存活判定（窗口在即活跃）

| 条件 | 结果 |
|---|---|
| SessionEnd + 有 iTerm 身份 | 记录 `sessionEndedAt`，保持 active |
| SessionEnd + 无 iTerm 身份 | done(.sessionEnd) |
| 快照可用，iTerm 会话存在 | active（忽略 claude 进程是否退出） |
| 快照可用，iTerm 连续 2 次缺失 | done(.windowClosed) |
| 快照可用，无 iTerm 身份 | 进程连续 2 次缺失 → done(.processExited) |
| 快照不可用 + 有 iTerm 身份 | 保持 active（不自动完成） |
| 快照不可用 + 无 iTerm 身份 | 进程兜底 |
| 手动完成（历史遗留） | 回填确认窗口仍开时清除 manual 并恢复 active |

轮询间隔：面板展开 3s、仅气泡 10s、失活 15s。

### 6.5 历史导入（最近 7 天全部对话）

- `TranscriptReader.recentConversations(days: 7, limit: 1000)`
  - 遍历 `~/.claude/projects/*/*.jsonl`，按文件 mtime 过滤最近 7 天
  - 只读 64KB 尾部；解析 `ai-title`、`last-prompt`、`sessionId`、`message.model`、`cwd`
  - 过滤无标题/prompt 的空壳；按 mtime 倒序
  - 忽略 `<synthetic>` 等合成模型，优先使用更早的真实模型
- `HistoryImporter`
  - 读取 store 中所有 active sessionId，跳过活跃会话
  - 构造 done 记录：`closedAt = 文件 mtime`、`source = .backfill`、`closeReason = .sessionEnd`
  - `SessionStore.upsertHistorical`：只按 sessionId/id 去重；已存在只更新元数据和时间，**绝不改变 status / pinned / manuallyDone / titleOverride**
- 启动时执行一次；每 600 秒再执行一次
- 完成区按天分组：今天 / 昨天 / `M月d日 EEE`，天内按最近活动倒序

### 6.6 恢复 / 聚焦与模型参数

**双击/恢复按钮**

- active 记录：按 `itermUUID` / `tty` 聚焦现有 iTerm 标签
- 找不到且可恢复，或 done 记录：新开 iTerm 窗口执行 resume
- 恢复成功后立即把记录切回 active；新会话的 SessionStart Hook 会再次确认

**AppleScript 两步执行**（避免 `command` 参数等待子进程导致超时）

```applescript
tell application "iTerm2"
  activate
  set newWin to (create window with default profile)
  tell current session of newWin
    write text shellCmd
  end tell
  select newWin
  return "OK"
end tell
```

**恢复命令**

```bash
cd '<cwd>' && \
ANTHROPIC_MODEL='<model>' ANTHROPIC_SMALL_FAST_MODEL='<model>' \
ANTHROPIC_DEFAULT_HAIKU_MODEL='<model>' ANTHROPIC_DEFAULT_SONNET_MODEL='<model>' \
ANTHROPIC_DEFAULT_OPUS_MODEL='<model>' ANTHROPIC_DEFAULT_FABLE_MODEL='<model>' \
CLAUDE_CODE_SUBAGENT_MODEL='<model>' \
claude --resume '<session-id>' --model '<model>'
```

- 模型优先级：记录中有效的 `model`（排除空值、`<synthetic>`）→ 设置页默认模型 → 内置 `deepseek-v4-flash[1m]`
- 所有动态值通过 argv + `quoted form of`，禁止拼接注入
- resume 超时 8 秒；快照/聚焦 3 秒
- 新窗口启动后由 Hook / 回填自动感知，列表无需特殊处理

### 6.7 列表 UI

**气泡**

- 56×56 Clawd 像素形象：方块身体、两只黑方眼、左右小钳、两条腿
- 动效：呼吸、眨眼、挥钳、新会话弹跳；尊重「减弱动态效果」
- 角标：活跃数，固定 Clawd 橙 `#D97757`（不跟随主题绿色）
- 右键菜单：展开/收起、钉住面板、开机启动、设置、日志、退出

**面板（320 宽，360–560 高）**

- 头部：Clawd 小图标、`Claude Code`、活跃数、图钉（钉住时有强调色圆底 + 倾斜 + 悬停放大）、重扫、设置、关闭
- 活跃列表：单一扁平列表，pinned 优先、其余按 `openedAt` 倒序
- 行布局：
  - 第一行：状态点 + 标题（可换行完整显示）+ 置顶图钉 + 悬停置顶按钮
  - 第二行：模型胶囊（无有效模型时隐藏）+ 路径（前省略，自研 hover 浮层显示完整路径）+ `31m ago` 等英文缩写时间
- 标题悬停显示完整标题；时间悬停显示完整中文时间
- 已完成区折叠标题 `已完成 (n)`；展开后按天分组
- 完成行：不显示置顶图标、不提供手动完成；右侧为「恢复会话」按钮（无 transcript 时置灰）
- 右键菜单：重命名、改分类、置顶/取消、复制 session id；已完成额外提供恢复会话

### 6.8 完成区按天分组

```
已完成 (63)
  今天 12
    ...
  昨天 12
    ...
  12月7日 周日 8
    ...
```

- 按 `closedAt ?? lastActivityAt` 的本地日期分组
- 日期降序，天内按最近活动降序
- 今天 / 昨天使用中文相对标签，其余 `M月d日 EEE`

### 6.9 外观设置

- 5 套预设：暖黄、米白、淡粉、薄荷（默认）、石墨暗色
- 背景 / 文字 / 强调色 `ColorPicker`、透明度 0.6–1.0、字体家族、字号 11–18
- 对比度 < 4.5:1 警告；字体不存在回退系统字体
- 行为：面板默认钉住、点击外部收起、开机启动、Hook 采集开关、默认模型
- 所有修改经 `PreferencesStore.update` 实时落盘

### 6.10 日志

- 异步串行写 `logs/claudecow-YYYY-MM-DD.log`
- 内存环形 5000 条 + `AsyncStream` 实时推送
- 保留天数（默认 7）与目录总量（默认 1GB）双限制，从最旧删除
- 日志窗口：实时滚动、级别过滤、关键字搜索、暂停/继续、复制、导出、清空内存
- 不记录 prompt 原文；Hook 错误单独写 `logs/hook.log`

### 6.11 启动 / 自启 / 崩溃恢复

- LaunchAgent `~/Library/LaunchAgents/com.claudecow.app.plist`
  - `RunAtLoad = true`
  - `KeepAlive = { SuccessfulExit: false }`：异常退出自动拉起，正常退出不重启
  - `ProcessType = Interactive`、`LimitLoadToSessionType = Aqua`
- 启动时加载 `sessions.json`；置顶 / 标题 / 分类 / 完成状态恢复
- 启动顺序：加载偏好 → 加载会话 → 监听 spool → 后台回填 → 存活监控 → 历史导入 → 日志流

### 6.12 打包

- `scripts/build-app.sh`：两次 `swift build --triple`（x86_64 / arm64）→ `lipo -create` → 组装 `.app` → `plutil -lint` → ad-hoc codesign → `lipo -archs` 断言 → 清理 quarantine
- `Info.plist`：`LSUIElement=true`、`NSAppleEventsUsageDescription`、`CFBundleIconFile=AppIcon`
- 应用图标：`tools/make_icon.swift` 绘制薄荷绿圆角底 + Clawd，`sips`/`iconutil` 生成 `AppIcon.icns`
- `scripts/install.sh`：构建 → 复制到 `~/Applications` → 安装 Hook → 合并配置 → 渲染/注册 LaunchAgent（不再重复 `open`）
- `scripts/uninstall.sh`：卸载 Hook / LaunchAgent / App；默认保留数据，`--purge` 删除

## 7. 验证与证据（2026-12-09 快照）

| 项目 | 结果 |
|---|---|
| Core 测试 | **89 项 / 11 suites 全绿** |
| 安装校验 | `bash scripts/verify.sh` 13/13 |
| 架构 | `lipo -archs` = `x86_64 arm64` |
| 签名 | ad-hoc codesign 校验通过 |
| 安装一致性 | 已安装二进制 sha1 = `dist` |
| LaunchAgent | `RunAtLoad=true`、`KeepAlive.SuccessfulExit=false` |
| 历史导入 | 最近 7 天扫描 65 个 transcript，导入 61 条 |
| 完成区分组 | 12-09:12、12-08:12、12-07:8、12-06:2、12-04:10、12-03:10、12-02:9 |
| 界面预览 | `dashboard-donedays.png`、`dashboard.png`、`bubble.png`、`clawd.png` 等 |

**手工验证**

1. 新开 iTerm 标签运行 claude → 2 秒内出现在活跃列表
2. 退出 claude 但保留标签 → 仍为活跃
3. 关闭标签 → 约 6–10 秒进入已完成
4. 双击/恢复按钮 → 新窗口 `cd` + 模型环境变量 + `claude --resume`；几秒内记录回到活跃
5. 完成区展开 → 最近 7 天按天分组
6. 悬停标题/路径 → 完整标题/完整路径
7. 置顶 → 重启/崩溃恢复后仍置顶
8. 设置 → 默认模型 / 颜色 / 字体 / Hook 开关 / 开机启动
9. 日志窗口实时滚动

## 8. 风险与已知边界

- ad-hoc 签名：重装后 macOS 可能再次询问「控制 iTerm2」，允许即可
- 早期会话的 transcript 可能已不存在：无模型、无法恢复，恢复按钮置灰；模型胶囊不显示
- `<synthetic>` 模型被过滤；无真实模型时恢复使用默认模型
- 同一标签页先后承载多个会话时，旧会话可能以 done 形式保留，当前会话以新 sessionId 活跃
- 旧的手动完成记录在窗口仍开时会被回填恢复为活跃（手动完成入口已移除）
- 重装时如果存在手动启动的旧实例，可能与 LaunchAgent 实例抢单实例锁；退出旧实例后再启动即可
- iTerm2 快照不可用时（权限/未运行），不按进程消失自动完成
- VS Code / Warp 等终端只做尽力兼容，不作为一等支持

## 9. 非目标

- Windows / Linux
- VS Code 内置终端标签级精确定位
- 修改或删除 Claude Code 的 transcript 文件
- 云端同步、多用户
- 会话内容全文搜索 / 摘要生成
