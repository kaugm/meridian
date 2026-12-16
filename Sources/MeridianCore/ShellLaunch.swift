import Foundation

/// How a terminal tab starts the user's shell: the executable, its
/// arguments and environment, plus a tiny integration script that reports
/// the working directory with OSC 7 (`ESC ] 7 ; file://host/path BEL`) from
/// the shell's own hooks, so the tab title follows `cd` without polling.
///
/// Ported from vtx's `ShellIntegration`, with its rule: the user's dotfiles
/// load unchanged. Nothing is written to them, and each shell finds the
/// integration through a side door:
///
/// - zsh: `ZDOTDIR` points at a bootstrap `.zshenv` that restores the
///   user's `ZDOTDIR`, sources their `.zshenv`, then adds chpwd/precmd
///   hooks. `.zprofile`, `.zshrc` and `.zlogin` then load as usual.
/// - bash: started with `--rcfile`, which replays the login startup files
///   and prepends to `PROMPT_COMMAND`.
/// - fish: a `vendor_conf.d` snippet found through `XDG_DATA_DIRS`.
///
/// The environment comes from the window's `ExecutionContext` (ADR 0004):
/// the AWS profile applies, credential variables go.
///
/// With a prompt colour (Settings › Terminal › Minimal prompt, ADR 0036),
/// zsh and bash show a single `❯` in that colour in place of the user's
/// prompt, set once their startup files have run; zsh turns it red after
/// a failed command. A prompt framework that redraws the prompt itself
/// (Powerlevel10k, Starship) still wins, and fish keeps its own prompt.
public enum ShellLaunch {
    /// What to hand to the pseudo-terminal.
    public struct Launch: Equatable, Sendable {
        public let executable: String
        public let arguments: [String]
        /// argv[0]; a leading dash makes zsh and fish start as login shells,
        /// as in Terminal.app.
        public let execName: String
        public let environment: [String: String]

        /// The environment as `NAME=value` strings, for the pty.
        public var environmentList: [String] { environment.map { "\($0.key)=\($0.value)" }.sorted() }
    }

    /// Where the integration scripts live.
    public static var directory: URL {
        AppPaths.support.appendingPathComponent("shell-integration", isDirectory: true)
    }

    /// Writes the integration scripts. Called before each new tab, which
    /// keeps the files in step with the app version; a script already on
    /// disk as it should be is only read, not written again (Phase 13).
    public static func install(in directory: URL = directory) throws {
        for (path, contents) in scripts {
            let url = directory.appendingPathComponent(path)
            if (try? Data(contentsOf: url)) == Data(contents.utf8) { continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Shell

    /// The user's login shell from the directory service, then `$SHELL`,
    /// then zsh.
    public static func loginShell() -> String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        if let shell = ProcessInfo.processInfo.environment["SHELL"],
           FileManager.default.isExecutableFile(atPath: shell) { return shell }
        return "/bin/zsh"
    }

    /// The shell to run: Settings › Terminal › Shell when it is executable,
    /// otherwise the login shell.
    public static func shell(configured: String) -> String {
        !configured.isEmpty && FileManager.default.isExecutableFile(atPath: configured) ? configured : loginShell()
    }

    // MARK: Launching

    /// An interactive shell with integration, in `directory`.
    ///
    /// - Parameters:
    ///   - base: the environment to start from (the app's own).
    ///   - searchPath: the login-shell `PATH` Meridian captured, so tools are
    ///     found even before the user's startup files run.
    ///   - context: the window's scope; the AWS profile applies. The viewed
    ///     tofu workspace does not: it is for Meridian's own commands only.
    ///   - promptColor: `#RRGGBB` for the minimal `❯` prompt, or nil to
    ///     leave the user's prompt alone.
    public static func interactiveShell(
        _ shell: String,
        directory: String,
        base: [String: String],
        searchPath: String,
        context: ExecutionContext,
        promptColor: String? = nil,
        integrationDirectory: URL = ShellLaunch.directory
    ) -> Launch {
        let name = (shell as NSString).lastPathComponent
        let integration = integrationDirectory.path
        var env = environment(shell: shell, directory: directory, base: base, searchPath: searchPath,
                              context: ExecutionContext(awsProfile: context.awsProfile))
        if let promptColor, isHexColor(promptColor) { env["MERIDIAN_PROMPT_COLOR"] = promptColor }
        var arguments: [String] = []
        var execName = "-" + name
        switch name {
        case "zsh":
            if let original = env["ZDOTDIR"] { env["MERIDIAN_ORIG_ZDOTDIR"] = original }
            env["ZDOTDIR"] = integration + "/zsh"
            env["MERIDIAN_INTEGRATION_DIR"] = integration
        case "bash":
            // --rcfile only applies to non-login interactive shells; the rc
            // file sources the login files itself.
            arguments = ["--rcfile", integration + "/bash/meridian.bash", "-i"]
            execName = name
        case "fish":
            let existing = env["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share"
            env["XDG_DATA_DIRS"] = integration + "/fish:" + existing
        default:
            break
        }
        return Launch(executable: shell, arguments: arguments, execName: execName, environment: env)
    }

    /// One command in a login shell (`shell -l -c '…'`), for
    /// `TerminalStore.runInteractive`: AWS SSO login, git credentials,
    /// `tofu init` with prompts. Unlike a plain shell tab, the viewed tofu
    /// workspace applies, since this is a command Meridian runs. Arguments
    /// are quoted; nothing is interpreted by the shell.
    public static func command(
        _ arguments: [String],
        shell: String,
        directory: String,
        base: [String: String],
        searchPath: String,
        context: ExecutionContext
    ) -> Launch {
        let env = environment(shell: shell, directory: directory, base: base, searchPath: searchPath, context: context)
        let line = arguments.map(quote).joined(separator: " ")
        return Launch(executable: shell, arguments: ["-l", "-c", line],
                      execName: (shell as NSString).lastPathComponent, environment: env)
    }

    /// The environment every terminal process starts with.
    static func environment(
        shell: String,
        directory: String,
        base: [String: String],
        searchPath: String,
        context: ExecutionContext
    ) -> [String: String] {
        var env = context.environment(base: base, searchPath: searchPath, purpose: .interactive)
        // Left over from however the app was launched; they would confuse
        // the shell or other tools.
        for name in ["TERM_SESSION_ID", "ITERM_SESSION_ID", "TERM_PROGRAM_VERSION", "__CFBundleIdentifier",
                     "XPC_SERVICE_NAME", "OLDPWD"] {
            env.removeValue(forKey: name)
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Meridian"
        env["SHELL"] = shell
        env["HOME"] = env["HOME"] ?? NSHomeDirectory()
        env["PWD"] = directory
        if env["LANG"] == nil && env["LC_ALL"] == nil && env["LC_CTYPE"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        return env
    }

    /// Whether `value` is `#RRGGBB`, the only form the integration
    /// scripts splice into a prompt.
    static func isHexColor(_ value: String) -> Bool {
        value.count == 7 && value.first == "#" && value.dropFirst().allSatisfy(\.isHexDigit)
    }

    /// Single-quotes `argument` for a POSIX shell (and fish), unless it is
    /// plainly safe.
    public static func quote(_ argument: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:@,+%")
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: OSC 7

    /// The local path in an OSC 7 report (`file://host/path`, or a bare
    /// path), or nil when it names another host (an ssh session).
    public static func directory(fromReport report: String, localHost: String) -> String? {
        if report.hasPrefix("/") { return report }
        guard let url = URL(string: report), url.scheme == "file" else { return nil }
        let host = url.host ?? ""
        func short(_ name: String) -> String {
            name.lowercased().split(separator: ".").first.map(String.init) ?? name.lowercased()
        }
        guard host.isEmpty || host == "localhost" || short(host) == short(localHost) else { return nil }
        return url.path.isEmpty ? "/" : url.path
    }

    // MARK: Scripts

    static let scripts: [(String, String)] = [
        ("zsh/.zshenv", zshEnv),
        ("zsh/meridian-integration.zsh", zshIntegration),
        ("bash/meridian.bash", bashRC),
        ("fish/fish/vendor_conf.d/meridian.fish", fishConf),
    ]

    private static let zshEnv = #"""
    # Meridian shell integration bootstrap. Restores the user's ZDOTDIR so the
    # remaining startup files (.zprofile, .zshrc, .zlogin) load as usual.
    if [[ -n "${MERIDIAN_ORIG_ZDOTDIR+x}" ]]; then
      ZDOTDIR="$MERIDIAN_ORIG_ZDOTDIR"
      unset MERIDIAN_ORIG_ZDOTDIR
    else
      unset ZDOTDIR
    fi
    {
      [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]] && builtin source "${ZDOTDIR:-$HOME}/.zshenv"
    } always {
      if [[ -o interactive && -n "$MERIDIAN_INTEGRATION_DIR" ]]; then
        builtin source "$MERIDIAN_INTEGRATION_DIR/zsh/meridian-integration.zsh"
      fi
      unset MERIDIAN_INTEGRATION_DIR
    }
    """#

    private static let zshIntegration = #"""
    # Reports the working directory to Meridian via OSC 7.
    _meridian_osc7() {
      emulate -L zsh
      local LC_ALL=C str="$PWD" out="" c hex i
      for (( i = 1; i <= ${#str}; i++ )); do
        c="${str[i]}"
        case "$c" in
          [a-zA-Z0-9/._~-]) out+="$c" ;;
          *) builtin printf -v hex '%%%02X' "'$c"; out+="$hex" ;;
        esac
      done
      builtin printf '\e]7;file://%s%s\a' "${HOST}" "$out"
    }
    autoload -Uz add-zsh-hook
    add-zsh-hook chpwd _meridian_osc7
    add-zsh-hook precmd _meridian_osc7
    # The minimal prompt: set at the first prompt, after .zshrc has set its
    # own, then the hook removes itself.
    # Meridian passes only #RRGGBB here (ShellLaunch.isHexColor).
    if [[ -n "$MERIDIAN_PROMPT_COLOR" ]]; then
      _meridian_prompt() {
        PROMPT="%(?.%F{$MERIDIAN_PROMPT_COLOR}.%F{red})❯%f "
        RPROMPT=""
        unset MERIDIAN_PROMPT_COLOR
        add-zsh-hook -d precmd _meridian_prompt
      }
      add-zsh-hook precmd _meridian_prompt
    fi
    """#

    private static let bashRC = #"""
    # Meridian: replay login shell startup, then report cwd via OSC 7.
    [ -r /etc/profile ] && . /etc/profile
    if [ -r ~/.bash_profile ]; then . ~/.bash_profile
    elif [ -r ~/.bash_login ]; then . ~/.bash_login
    elif [ -r ~/.profile ]; then . ~/.profile
    fi
    _meridian_osc7() {
      local LC_ALL=C s="$PWD" out="" c i
      for (( i = 0; i < ${#s}; i++ )); do
        c="${s:i:1}"
        case "$c" in
          [a-zA-Z0-9/._~-]) out+="$c" ;;
          *) printf -v c '%%%02X' "'$c"; out+="$c" ;;
        esac
      done
      printf '\e]7;file://%s%s\a' "$HOSTNAME" "$out"
    }
    PROMPT_COMMAND="_meridian_osc7${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
    # The minimal prompt, after the login files have set their own.
    if [[ "$MERIDIAN_PROMPT_COLOR" =~ ^#[0-9A-Fa-f]{6}$ ]]; then
      c="${MERIDIAN_PROMPT_COLOR:1}"
      PS1="\[\e[38;2;$((16#${c:0:2}));$((16#${c:2:2}));$((16#${c:4:2}))m\]❯\[\e[0m\] "
      unset c MERIDIAN_PROMPT_COLOR
    fi
    """#

    private static let fishConf = #"""
    # Meridian: report cwd via OSC 7.
    status is-interactive; or exit
    function __meridian_osc7 --on-variable PWD
        printf '\e]7;file://%s%s\a' $hostname (string escape --style=url -- $PWD)
    end
    function __meridian_osc7_prompt --on-event fish_prompt
        __meridian_osc7
    end
    """#
}
