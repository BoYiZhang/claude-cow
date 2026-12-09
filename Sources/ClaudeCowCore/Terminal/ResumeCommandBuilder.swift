import Foundation

/// iTerm2 与 Terminal.app 共用的 resume shell 命令构建。
public enum ResumeCommandBuilder {
    /// 恢复时保持模型一致所需的环境变量，顺序与历史行为一致。
    static let modelEnvironmentVariables = [
        "ANTHROPIC_MODEL",
        "ANTHROPIC_SMALL_FAST_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL",
        "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_OPUS_MODEL",
        "ANTHROPIC_DEFAULT_FABLE_MODEL",
        "CLAUDE_CODE_SUBAGENT_MODEL",
    ]

    /// 生成 `cd <cwd> && [模型环境变量] claude --resume <sessionId> [--model <model>]`。
    ///
    /// 所有动态值都经过 shell 单引号转义。
    public static func shellCommand(cwd: String, sessionId: String, model: String?) -> String {
        var command = "cd " + ShellQuoting.shellQuote(cwd) + " && "
        let modelName = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !modelName.isEmpty {
            let quoted = ShellQuoting.shellQuote(modelName)
            for name in modelEnvironmentVariables {
                command += "\(name)=\(quoted) "
            }
        }
        command += "claude --resume " + ShellQuoting.shellQuote(sessionId)
        if !modelName.isEmpty {
            command += " --model " + ShellQuoting.shellQuote(modelName)
        }
        return command
    }
}
