import Foundation

/// iTerm2 AppleScript 脚本构建。
///
/// 所有动态值通过 argv 传入，禁止拼接到脚本正文，避免注入。
public enum ITermScriptBuilder {
    /// 列出全部 window/tab/session 的 uuid、tty、name。
    ///
    /// 注意：在 `tell application "iTerm2"` 内不要使用裸 `tab`，它会解析成
    /// iTerm2 的同名 `tab` 类并输出字面量 "tab"，导致快照解析不到任何 session。
    public static func snapshotScript() -> String {
        """
        tell application "iTerm2"
          set output to ""
          set sep to (character id 9)
          set nl to (character id 10)
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                set output to output & (id of s as text) & sep & (tty of s as text) & sep & (name of s as text) & nl
              end repeat
            end repeat
          end repeat
          return output
        end tell
        """
    }

    /// 聚焦：先按 UUID 匹配，再按 tty 匹配。
    public static func focusScript() -> String {
        """
        on run argv
          set targetUUID to item 1 of argv
          set targetTTY to item 2 of argv
          tell application "iTerm2"
            activate
            if targetUUID is not "" then
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if (id of s as text) is targetUUID then
                      if miniaturized of w then set miniaturized of w to false
                      select w
                      select t
                      select s
                      return "OK"
                    end if
                  end repeat
                end repeat
              end repeat
            end if
            if targetTTY is not "" then
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if (tty of s as text) is targetTTY then
                      if miniaturized of w then set miniaturized of w to false
                      select w
                      select t
                      select s
                      return "OK"
                    end if
                  end repeat
                end repeat
              end repeat
            end if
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
          tell application "iTerm2"
            activate
            set newWin to (create window with default profile)
            tell current session of newWin
              write text shellCmd
            end tell
            select newWin
            return "OK"
          end tell
        end run
        """
    }
}
