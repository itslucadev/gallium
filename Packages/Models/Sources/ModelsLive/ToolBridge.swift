import Foundation

/// Connects an agent to the tool server over standard input and output. An agent may save everything it is told about
/// a session, so it is told only this script. The secret comes from the environment and never reaches a file or an
/// argument list.
enum ToolBridge {
    static let secretVariable = "GALLIUM_MCP_SECRET"

    /// Bash, because it hands the secret to curl through a pipe: `printf` is built in and shows in no process list.
    static func script(address: String) -> String {
        """
        #!/bin/bash
        while IFS= read -r message; do
          answer=$(printf '%s' "$message" | /usr/bin/curl -q --silent --fail --noproxy '*' \\
            --config <(printf 'header = "Authorization: Bearer %s"\\n' "$\(secretVariable)") \\
            --header 'Content-Type: application/json' --data-binary @- '\(address)') || exit 1
          [ -z "$answer" ] || printf '%s\\n' "$answer"
        done

        """
    }
}
