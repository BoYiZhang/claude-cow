import Foundation

/// Terminal.app AppleScript 脚本构建。
///
/// 所有动态值通过 argv 传入，禁止拼接到脚本正文，避免注入。
public enum AppleTerminalScriptBuilder {
    /// 列出全部 window/tab 的 tty 与窗口名称。
    ///
    /// Terminal.app 没有稳定的 session UUID，只能按 tty 识别标签页。
    public static func snapshotScript() -> String {
        """
        tell application "Terminal"
          set output to ""
          set sep to (character id 9)
          set nl to (character id 10)
          repeat with w in windows
            repeat with t in tabs of w
              set output to output & (tty of t as text) & sep & (name of w as text) & nl
            end repeat
          end repeat
          return output
        end tell
        """
    }

    /// 聚焦：按 tty 匹配标签页，恢复最小化窗口并置前。
    public static func focusScript() -> String {
        """
        on run argv
          set targetTTY to item 1 of argv
          tell application "Terminal"
            activate
            repeat with w in windows
              repeat with t in tabs of w
                if (tty of t as text) is targetTTY then
                  if miniaturized of w then set miniaturized of w to false
                  set frontmost of w to true
                  set selected tab of w to t
                  return "OK"
                end if
              end repeat
            end repeat
            return "NOT_FOUND"
          end tell
        end run
        """
    }

    /// 新窗口 resume：直接执行调用方构建好的 shell 命令。
    public static func resumeScript() -> String {
        """
        on run argv
          set shellCmd to item 1 of argv
          tell application "Terminal"
            activate
            do script shellCmd
            return "OK"
          end tell
        end run
        """
    }
}
