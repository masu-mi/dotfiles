#!/usr/bin/env bash
# e-Gov法令MCP（egov-law）の登録を各AIツールのMCP設定へ反映する（macOS・Linux共通）
#   定義: mcp/servers.json の egov-law エントリ / 起動: bin/mcp-egov-law（版は mise.toml）
#   使い方: mcp-egov-law-sync.sh [--dry-run] [tool...]
#   tool: claude-code claude-desktop gemini copilot opencode cline
#   tool省略時: 設定ファイル（Claude Codeは claude コマンド）が既に存在するツールだけに反映する
#   servers.json 内の @DOTFILES@ / @HOME@ は実パスに置換される
#   詳細: docs/20261202-egov-law-mcp.md
set -euo pipefail
DOTFILES="${DOTFILES:-$(cd "$(dirname "$0")/.." && pwd)}"
SRC="$DOTFILES/mcp/servers.json"
DRY=0; [ "${1:-}" = "--dry-run" ] && { DRY=1; shift; }

command -v jq >/dev/null || { echo "jq が必要です（macOS: brew install jq / Debian系: sudo apt install jq / Fedora: sudo dnf install jq）" >&2; exit 1; }

# --- OSごとの設定ディレクトリ -------------------------------------------
XDG_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
case "$(uname -s)" in
  Darwin) APP_SUPPORT="$HOME/Library/Application Support" ;;
  Linux)  APP_SUPPORT="$XDG_CONFIG" ;;
  *) echo "未対応のOSです: $(uname -s)" >&2; exit 1 ;;
esac
# VS Code のユーザーディレクトリ（Insiders / VSCodium 等は VSCODE_USER_DIR で上書き）
VSCODE_USER_DIR="${VSCODE_USER_DIR:-$APP_SUPPORT/Code/User}"

config_path() {
  case "$1" in
    claude-desktop) echo "$APP_SUPPORT/Claude/claude_desktop_config.json" ;;
    gemini)         echo "$HOME/.gemini/settings.json" ;;
    copilot)        echo "${COPILOT_HOME:-$HOME/.copilot}/mcp-config.json" ;;
    opencode)       # opencode.json を優先、無ければ既存の opencode.jsonc
                    if [ ! -e "$XDG_CONFIG/opencode/opencode.json" ] && [ -e "$XDG_CONFIG/opencode/opencode.jsonc" ]; then
                      echo "$XDG_CONFIG/opencode/opencode.jsonc"
                    else
                      echo "$XDG_CONFIG/opencode/opencode.json"
                    fi ;;
    cline)          echo "$VSCODE_USER_DIR/globalStorage/saoudrizwan.claude-dev/settings/cline_mcp_settings.json" ;;
  esac
}

# --- 対象ツールの決定 ---------------------------------------------------
if [ $# -gt 0 ]; then
  TOOLS=("$@")
else
  TOOLS=()
  command -v claude >/dev/null && TOOLS+=(claude-code)
  for t in claude-desktop gemini copilot opencode cline; do
    [ -e "$(config_path "$t")" ] && TOOLS+=("$t")
  done
  echo "対象: ${TOOLS[*]:-(なし)}"
fi

SERVERS=$(sed -e "s|@DOTFILES@|$DOTFILES|g" -e "s|@HOME@|$HOME|g" "$SRC" | jq '.mcpServers')

# 既存ファイルの指定キー配下へサーバー定義をマージ（他の設定は保持・バックアップ作成）
merge() { # $1=file $2=jq-path $3=servers-json
  local f="$1" path="$2" s="$3" cur out
  cur=$( [ -s "$f" ] && cat "$f" || echo '{}' )
  if ! out=$(jq --argjson s "$s" "$path = (($path // {}) + \$s)" <<<"$cur" 2>/dev/null); then
    echo "skip: $f はjqで読めません（コメント付きJSONCなど）。手で追記してください" >&2; return 0
  fi
  if [ $DRY -eq 1 ]; then echo "--- $f"; echo "$out"; return; fi
  mkdir -p "$(dirname "$f")"
  [ -s "$f" ] && cp "$f" "$f.bak.$(date +%Y%m%d%H%M%S)"
  printf '%s\n' "$out" > "$f"; echo "updated: $f"
}

for t in ${TOOLS[@]+"${TOOLS[@]}"}; do case "$t" in
  claude-code)
    # ~/.claude.json は状態も持つので直接編集せずCLIで登録
    for name in $(jq -r 'keys[]' <<<"$SERVERS"); do
      def=$(jq -c --arg n "$name" '.[$n] + {type:"stdio"}' <<<"$SERVERS")
      if [ $DRY -eq 1 ]; then echo "claude mcp add-json --scope user $name '$def'"; continue; fi
      claude mcp remove --scope user "$name" >/dev/null 2>&1 || true
      claude mcp add-json --scope user "$name" "$def"
    done ;;
  claude-desktop|gemini|cline)
    merge "$(config_path "$t")" '.mcpServers' "$SERVERS" ;;
  copilot)
    merge "$(config_path "$t")" '.mcpServers' "$(jq 'map_values(. + {type:"stdio"})' <<<"$SERVERS")" ;;
  opencode)
    # opencode は mcp 直下にサーバー名を並べる（type: local、command は配列）
    merge "$(config_path "$t")" '.mcp' \
      "$(jq 'map_values({type:"local", command:([.command] + (.args // [])), environment:(.env // {}), enabled:true})' <<<"$SERVERS")" ;;
  *) echo "unknown tool: $t" >&2 ;;
esac; done
