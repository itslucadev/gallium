import Foundation
import Synchronization

/// Recognizes shell text that destroys data, takes over the Mac or hides what it runs. It is never typed, anywhere:
/// text that is harmless in a note can be one paste away from a terminal.
enum ShellRisk {
    static func isDangerous(_ text: String) -> Bool {
        // The time for one piece grows with the square of its length, so long texts are read in overlapping pieces.
        let characters = Array(text)
        return stride(from: 0, to: max(1, characters.count - overlap), by: length - overlap).contains { start in
            isDangerous(piece: String(characters[start..<min(start + length, characters.count)]))
        }
    }

    private static let length = 2000
    private static let overlap = 500

    private static func isDangerous(piece text: String) -> Bool {
        // Characters written as codes only serve to hide a command.
        if matches(text, #"\$'[^']*\\(?:x|u|[0-7])"#) { return true }
        let plain = simplified(text)
        // {rm,-rf,/} runs like the same words with spaces.
        let expanded = plain.contains("{") ? plain.replacing(/[{},]/, with: " ") : nil
        return patterns.contains { pattern in
            matches(plain, pattern) || expanded.map { matches($0, pattern) } ?? false
        }
    }

    /// What the shell would see: without quotes, escapes, line continuations and empty variables.
    private static func simplified(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCompatibilityMapping.unicodeScalars {
            let properties = scalar.properties
            if scalar == "\n" || scalar == "\r" || scalar == "\u{2028}" || scalar == "\u{2029}" {
                scalars.append("\n")
            } else if properties.isWhitespace {
                scalars.append(" ")
            } else if !properties.isDefaultIgnorableCodePoint, properties.generalCategory != .control,
                properties.generalCategory != .format
            {
                scalars.append(scalar)
            }
        }
        return FoldedText.fold(String(scalars))
            .replacing("\\\n", with: "")
            .replacing(/\$\{?ifs\}?/, with: " ")
            .replacing(/\$[@*]|\$\{[@*]\}/, with: "")
            .replacing(/["'\\]/, with: "")
            .replacing(/[ ]+/, with: " ")
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        let expression = compiled.withLock { cache in
            if let known = cache[pattern] { return known }
            // The patterns are constants; the tests compile every one of them.
            let new = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
            cache[pattern] = new
            return new
        }
        return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static let compiled = Mutex<[String: NSRegularExpression]>([:])

    /// Where a command can begin.
    private static let start = #"(?:^|[;&|(`$%#>]|\bthen|\bdo)\s*"#
    private static let shells =
        #"(?:/\S*/)?(?:env\s+)?(?:(?:ba|z|k|c|tc|da|fi)?sh|python[\d.]*|perl|ruby|node|php|osascript)\b"#

    private static let patterns = [
        // Deleting and overwriting
        #"(?<![\w-])rm\s+(?:[^\n;|&]*\s)?--?(?:[a-z]*[rf][a-z]*|recursive|force|no-preserve-root)\b"#,
        #"(?<![\w-])rm\s+[^\n;|&]*(?:[~*]|\$home|(?:^|\s)/)"#,
        #"\bfind\s[^\n]*\s-(?:delete\b|exec(?:dir)?\s+(?:/\S*/)?(?:rm|sh|bash|zsh)\b)"#,
        #"\bxargs\s[^\n]*\b(?:rm|sh|bash|zsh)\b"#,
        #"\bdd\s[^\n]*\bof=|\bmkfs|\bnewfs_|\bshred\s+-|(?<!\w)srm\s"#,
        #"\bdiskutil\s+(?:\w+\s+)?(?:erase|partitiondisk|zerodisk|randomdisk|reformat|delete)"#,
        #">\s*/dev/(?:r?disk|sd|hd|nvme)|\bmv\s[^\n]*\s/dev/null"#,
        #"\bgit\s+push\s[^\n;]*(?:--force|\s-f\b|--mirror|--delete)|\bgit\s+reset\s+--hard|\bgit\s+clean\s+-\w*f"#,
        #"\bdrop\s+(?:table|database|schema)\s|\btruncate\s+table\s|\brmtree\("#,
        #"\bkubectl\s+delete\s|\bterraform\s+destroy|\bdocker\s+system\s+prune|\bremove-item\s[^\n]*-recurse"#,
        // Rights and system protection
        start + #"(?:sudo|doas|su\s+-)(?:\s|$)"#, #"\bsudo\s+-?\w*\s*(?:rm|sh|bash|zsh|dd|chmod|chown|tee|cp|mv)\b"#,
        #"\bchmod\s+[^\n;]*(?:-\w*r\b|\b0?777\b|\+s\b)|\bchown\s+[^\n;]*-\w*r\b"#,
        #"\bcsrutil\s|\bspctl\s+-|\bnvram\s+-|\btmutil\s+(?:delete|disable)|\bdefaults\s+delete\s|\bdscl\s+[./]"#,
        #"\blaunchctl\s+(?:bootout|bootstrap|unload|load|remove|submit)|\bcrontab\s+-"#,
        #"\bsecurity\s+(?:find|dump|delete|export|unlock)-"#,
        #"\b(?:shutdown|halt|reboot)\s+-|\bkill\s+-(?:9|kill)\s+-1\b|\bkillall\s+-"#,
        #"\(\)\s*\{[^}]*\|[^}]*&\s*\}"#,
        // Running code from elsewhere, or code nobody can read
        #"\|\s*(?:sudo\s+)?"# + shells, #"(?:^|[\s;&|(])(?:ba|z|k|da)?sh\s+(?:-\w+\s+)*(?:-\w*c\b|<\()"#,
        #"\b(?:python[\d.]*|perl|ruby|node|php)\s+-(?:c|e|r)\b|\bosascript\s+-"#,
        #"\beval\s+[$`(]|(?:\bsource|(?:^|\s)\.)\s+<\("#, #"(?:\$\(|`|<\()\s*(?:curl|wget|base64)\b"#,
        #"\bbase64\s+(?:-d|--decode)\b[^\n]*\|"#, start + #"\$(?:\{?[a-z_]\w*\}?)\s+-"#,
        // Sending files away
        #"/dev/(?:tcp|udp)/|\bnc\s[^\n]*-\w*e\b"#,
        #"\bcurl\s[^\n;]*(?:-d|-f|-t|--data\S*|--form|--upload-file)[\s=]*\S*@"#,
        #"\bcurl\s[^\n;]*(?:-t|--upload-file)\s"#,
    ]
}
