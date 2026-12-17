# SlimSkydive Computer Use — Portable Plugin & Universal Skill

Package of **SlimSkydive**'s native macOS desktop control capabilities as a standard **MCP Stdio Server (`slimskydive-mcp`)** + **Universal Agent Skill (`SKILL.md`)** + **Antigravity Plugin (`plugin.json`)**.

Works across **Antigravity**, **Codex CLI**, **Claude Code**, and **any MCP-compatible agent harness**.

## Quick Install

From the repository root (after running `./install.sh` once):

```bash
# Install into Antigravity (~/.gemini/config/plugins/slimskydive-computer-use)
./plugin/install_plugin.sh --antigravity

# Install universal skill for Codex (~/.codex/skills/slimskydive-computer-use)
./plugin/install_plugin.sh --codex

# Install universal skill for Claude Code / generic harness (~/.claude/skills/slimskydive-computer-use)
./plugin/install_plugin.sh --claude

# Install everywhere at once
./plugin/install_plugin.sh --all
```

## Generic MCP Server Config (Codex / Claude Code / Any MCP Harness)

**JSON (`mcp_config.json` / Claude Code / Any MCP Harness):**
```json
{
  "mcpServers": {
    "slimskydive-computer-use": {
      "command": "/path/to/SlimSkydive/.venv/bin/slimskydive-mcp",
      "args": []
    }
  }
}
```

**TOML (`~/.codex/config.toml`):**
```toml
[mcp_servers.slimskydive-computer-use]
command = "/path/to/SlimSkydive/.venv/bin/slimskydive-mcp"
args = []
```
