# ClaudeCow 端到端验证清单

对应设计文档《ClaudeCow 设计》「验证方案 · 手工端到端」14 条。每项完成后勾选，并在「证据」列记录命令、退出码或截图路径。

前置准备：

```bash
bash scripts/build-app.sh          # 产物 dist/ClaudeCow.app，lipo -archs 应为 x86_64 arm64
bash scripts/install.sh            # 构建（如需）→ 安装 → Hook → LaunchAgent → 启动
bash scripts/verify.sh             # 只读校验，全部 PASS 后再开始手工验证
```

## 清单

- [ ] **1. 安装与首次授权**
  - 执行 `bash scripts/install.sh`，首次使用时会分别提示「控制 iTerm2」「控制 Terminal」自动化授权（也可在系统设置中手动开启），允许后 App 正常工作。
  - 证据：

- [ ] **2. 新会话自动登记**
  - 新开 iTerm2 标签运行 `claude`，2 秒内列表出现对应行，标题与 cwd 正确。
  - 证据：

- [ ] **3. 切回会话**
  - 双击列表行，iTerm2 精确切到对应标签；最小化的窗口会恢复。
  - 证据：

- [ ] **4. 关闭标签自动完成**
  - 关闭标签后 10–20 秒内该行进入「已完成」；另测 `kill -HUP <pid>` 同样进入完成区。
  - 证据：

- [ ] **5. 恢复已完成会话**
  - 双击已完成项，新窗口执行 `cd <cwd> && claude --resume <id>`，记录变回 active。
  - 证据：

- [ ] **6. App 重启恢复状态**
  - 退出并重启 App，会话、置顶、完成状态、气泡位置、面板钉住状态均恢复。
  - 证据：

- [ ] **7. 开机自启**
  - 注销或重启登录后，LaunchAgent 拉起 App，气泡自动出现。
  - 证据（`launchctl print gui/$(id -u)/com.claudecow.app`）：

- [ ] **8. 钉住与收起**
  - 钉住面板后点击其他 App 不收起；取消钉住后，外部点击或 ESC 收起。
  - 证据：

- [ ] **9. 多显示器位置**
  - 拖到第二块屏，重启后仍在同一屏；拔掉该屏后气泡不越界。
  - 证据：

- [ ] **10. 外观设置**
  - 修改主题色/字体后立即全局生效，重启后保留；非法配色给出对比度警告。
  - 证据：

- [ ] **11. 日志查看器**
  - 新日志 1 秒内出现并自动滚底；向上滚动时暂停自动滚动；把上限临时设为 1MB/1 天后，确认旧文件被删且 App 不卡。
  - 证据：

- [ ] **12. 权限拒绝与恢复**
  - 拒绝自动化权限时显示提示与跳转入口；`tccutil reset` 后重新授权可恢复。
  - 证据：

- [ ] **13. Hook 幂等与卸载清理**
  - 连续执行两次 Hook 安装，`settings.json` 语义不变；卸载后原有 hooks 完好。
  - 证据（建议附 `python3 tools/hook_manager.py install --dry-run` 的 diff）：

- [ ] **14. 回填与规模**
  - 空库启动且已有 8 个 `claude` 进程时，回填 8 条且无重复；100+ 记录时滚动与轮询不卡。
  - 证据：

## Terminal.app 兼容

- [ ] **15. Terminal 会话识别**
  - 在 Terminal.app 标签中运行 `claude`，列表出现对应行；`sessions.json` 中该记录 `terminalKind` 为 `appleTerminal`，重启 App 后保持。
  - 证据：

- [ ] **16. Terminal 会话聚焦**
  - 双击活跃的 Terminal 会话，Terminal.app 前置并选中对应 tty 的标签页；最小化窗口会恢复。
  - 证据：

- [ ] **17. Terminal 会话恢复**
  - 双击已完成的 Terminal 会话，Terminal.app 新窗口执行 `cd <cwd> && claude --resume <sessionId>`，记录回到活跃；Terminal.app 未运行时会被启动。
  - 证据：

- [ ] **18. 运行状态与授权展示**
  - 设置页分别显示 iTerm2 / Terminal 的运行状态与自动化授权状态；未授权时可跳转「系统设置 → 隐私与安全性 → 自动化」。
  - 未运行的终端不应被探测（日志中不出现该终端的快照调用）。
  - 证据：

## 收尾

- [ ] 所有证据已留存：命令与退出码、`sessions.json` 内容、osascript 返回、`lipo -archs` 输出、日志片段。
- [ ] `bash scripts/verify.sh` 退出码为 0。
- [ ] 卸载验证：`bash scripts/uninstall.sh` 后 App/Hook/LaunchAgent 清理干净，`~/Library/Application Support/ClaudeCow` 保留；`--purge` 后数据目录删除。
