#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_SRC="$ROOT/plugin/slimskydive-computer-use"
MCP_BIN="$ROOT/.venv/bin/slimskydive-mcp"

if [ ! -x "$MCP_BIN" ]; then
  if command -v slimskydive-mcp >/dev/null 2>&1; then
    MCP_BIN="$(command -v slimskydive-mcp)"
  else
    echo "[ERR] slimskydive-mcp not found. Run ./install.sh first." >&2
    exit 1
  fi
fi

install_antigravity() {
  local dst="$HOME/.gemini/config/plugins/slimskydive-computer-use"
  mkdir -p "$dst"
  rm -rf "$dst/skills" "$dst/rules" "$dst/assets"
  cp -R "$BUNDLE_SRC/." "$dst/"
  cat > "$dst/mcp_config.json" <<EOF
{
  "mcpServers": {
    "slimskydive-computer-use": {
      "command": "$MCP_BIN",
      "args": []
    }
  }
}
EOF
  echo "[OK] Installed Antigravity plugin -> $dst"
  echo "     MCP command: $MCP_BIN"
}

install_codex() {
  local dst="$HOME/.codex/skills/slimskydive-computer-use"
  mkdir -p "$dst"
  cp "$BUNDLE_SRC/skills/slimskydive-computer-use/SKILL.md" "$dst/SKILL.md"
  echo "[OK] Installed Codex skill -> $dst/SKILL.md"
  echo "     Add to ~/.codex/config.toml:"
  cat <<EOF

[mcp_servers.slimskydive-computer-use]
command = "$MCP_BIN"
args = []
EOF
}

install_claude() {
  local dst="$HOME/.claude/skills/slimskydive-computer-use"
  mkdir -p "$dst"
  cp "$BUNDLE_SRC/skills/slimskydive-computer-use/SKILL.md" "$dst/SKILL.md"
  echo "[OK] Installed Claude / generic harness skill -> $dst/SKILL.md"
  echo "     Add to your MCP config:"
  cat <<EOF
{
  "mcpServers": {
    "slimskydive-computer-use": {
      "command": "$MCP_BIN",
      "args": []
    }
  }
}
EOF
}

MODE="${1:---antigravity}"
case "$MODE" in
  --antigravity) install_antigravity ;;
  --codex)       install_codex ;;
  --claude)      install_claude ;;
  --all)
    install_antigravity
    install_codex
    install_claude
    ;;
  *)
    echo "Usage: $0 [--antigravity | --codex | --claude | --all]" >&2
    exit 1
    ;;
esac
