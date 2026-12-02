# e-Gov法令MCP 導入手順書（dotfiles共通管理）

- 作成日: 2026-12-02
- 対象OS: macOS / Linux（どちらでも同じ手順・同じスクリプト）
- 配置: `~/dotfiles`
- 想定する作業者: Claude Code（この手順書を読んで実施する）

---

## 0. Claude Code への作業指示

この手順書に沿って、e-Gov法令MCPサーバーを複数ツールで共有できる形で導入してください。

- 作業ディレクトリは `~/dotfiles`。
- **最初にOSと既存構成を確認する**: `uname -s`、bash と jq と node（20以上）の有無。続けて `bin/` `scripts/` `opencode/` `vscode-user/` `claude/` `.claude/` `setupscript/` の中身と、各ツール設定がsymlinkかどうか（`ls -la ~/.config/opencode ~/.gemini ~/.copilot` など）。手順書の配置ルールと既存の慣習が違う場合は、既存の慣習に合わせ、変えた点を報告する。
- 各ツールの設定ファイルへの書き込み（4-5）は、まず `--dry-run` の結果を見せ、了承を得てから実行する。
- 反映対象はスクリプトが自動で決める（設定ファイルが既にあるツールだけ）。新しく使い始めるツールがある場合だけ、名前を引数で指定する。
- コミットは作業内容を報告し、了承を得てから行う。

### チェックリスト

- [ ] 1. OS・前提コマンド・既存構成の確認と差分の報告
- [ ] 2. `bin/mcp-egov-law` 作成（最新版を `npm view` で確認してピン留め）
- [ ] 3. `mcp/servers.json` 作成
- [ ] 4. `scripts/mcp-egov-law-sync.sh` 作成
- [ ] 5. `--dry-run` 結果の確認 → 反映
- [ ] 6. 各ツールでの接続確認（5章）
- [ ] 7. `.gitignore` に `*.bak.*` 追加、コミット

---

## 1. 概要

デジタル庁の **e-Gov法令API Version 2**（認証不要・無料）をラップしたMCPサーバーを、手元の複数のAIツールから同じ設定で使えるようにする。

方針:

- **正は1か所**: サーバー定義は `~/dotfiles/mcp/servers.json` だけに書く。
- **起動はラッパー経由**: 全ツールが `~/dotfiles/bin/mcp-egov-law` を呼ぶ。パッケージ名・バージョン・Nodeのパス解決はラッパー内に閉じ込める（GUIアプリがログインシェルのPATHを継承しない問題もここで吸収）。
- **反映はスクリプト**: `~/dotfiles/scripts/mcp-egov-law-sync.sh` がOSを判定し、各ツールの設定ファイルへ**マージ**する（既存の他サーバーや設定は残し、バックアップを作る）。各ツールの設定ファイルごとsymlinkにはしない。Claude Codeの `~/.claude.json` のように状態も書き込まれるファイルがあるため。

対象ツール: Claude Code / Claude Desktop / Gemini CLI / GitHub Copilot（VS Code・Copilot CLI共通）/ opencode / Cline

前提コマンド: bash（連想配列などbash 4以降の機能は使っていないので、macOS標準の3.2でも動く想定。Linux上のbash 5で動作確認済み）、jq、Node.js 20以上（npx）。

## 2. 候補の比較と選定

いずれも非公式OSS（デジタル庁公式のMCPサーバーは確認できず）。いずれもMITライセンス。

| 候補 | 実行環境・導入 | 主なツール | 強み | 気になる点 |
|---|---|---|---|---|
| **@codeagentjp/egov-law-mcp**（SHAYOUWORLD） | Node 20+ / `npx -y` | search_laws, get_article, get_law, find_related_laws | 結果に法令ID・改正ID・取得時刻・e-Gov URLが必ず付く／`asof`で時点指定／リクエスト直列化＋5分キャッシュ／単一 .mjs で監査しやすい | MVP段階・ツール数は少なめ |
| kannkyo/e-gov-law-mcp | Node / `npx github:…` またはClaude Codeプラグイン | search_laws, get_law_revisions, get_law_data, get_attachment, search_keyword, download_law_file | API v2をほぼ網羅（添付・ファイルDL・改正履歴）／調査手順スキル同梱 | npm未公開でGitHub直参照（版固定しにくい）／Glama上で Inactive |
| egov-law-mcp（takurot, PyPI） | Python 3.10+ / `uvx` | search_laws, get_law_article, get_law_full_text, get_law_revisions, keyword_search, list_law_types | 条文をMarkdown化／キーワード横断検索 | v0.1.0のみ（2026-01）／時点指定の記載なし |
| ryoooo/e-gov-law-mcp | Python / clone + `uv` | 8ツール（バッチ検索等） | 機能が多い・略称→正式名称変換 | パッケージ配布なしでclone前提 |
| @gonuts555/e-gov-mcp | Node 18+ / `npx` | search_laws, get_law_data ほか | プリフェッチ・キャッシュ | 税法向けに最適化 |

**選定: @codeagentjp/egov-law-mcp**

- npm配布でバージョン固定でき、複数ツール・複数マシンで同じものを動かせる。
- 出典（法令ID・改正ID・URL）が必ず返るので、条文引用の検証がしやすい。
- 時点指定（`asof`）でAPI v2の目玉機能が使える。

添付・本文ファイルのダウンロードまで必要になったら、kannkyo版を同じ仕組みで2台目として追加する（6章）。

## 3. 構成

```
~/dotfiles/
├── mcp/
│   └── servers.json        # 正：MCPサーバー定義（mcpServers形式）
├── bin/
│   └── mcp-egov-law        # 起動ラッパー（パッケージ・版・PATHを管理）
├── scripts/
│   └── mcp-egov-law-sync.sh         # 各ツールの設定へマージ反映
└── docs/
    └── 20261202-egov-law-mcp.md  # この手順書
```

設定ファイルの場所はOSで変わる。スクリプトは `uname -s` で判定し、下の場所を使う（`$XDG` は `${XDG_CONFIG_HOME:-~/.config}`）。

| ツール | macOS | Linux | キー |
|---|---|---|---|
| Claude Code | `~/.claude.json` | `~/.claude.json` | `claude mcp add-json --scope user` で登録 |
| Claude Desktop | `~/Library/Application Support/Claude/claude_desktop_config.json` | `$XDG/Claude/claude_desktop_config.json` | `mcpServers` |
| Gemini CLI | `~/.gemini/settings.json` | 同左 | `mcpServers` |
| GitHub Copilot（VS Code「Copilot Global」・Copilot CLI共通） | `${COPILOT_HOME:-~/.copilot}/mcp-config.json` | 同左 | `mcpServers`（`type: stdio`付き） |
| opencode | `$XDG/opencode/opencode.json` | 同左 | `mcp.servers`（`type: local`、command配列） |
| Cline | `~/Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/settings/cline_mcp_settings.json` | `$XDG/Code/User/globalStorage/saoudrizwan.claude-dev/settings/cline_mcp_settings.json` | `mcpServers` |

補足:

- Claude Desktopは公式のLinux版がない。Linuxで使っていなければ設定ファイルが無いので、自動的に対象外になる。
- VS Code Insiders・VSCodium・リモート環境などでユーザーディレクトリが違う場合は、`VSCODE_USER_DIR` 環境変数で上書きする（例: `VSCODE_USER_DIR=~/.config/VSCodium/User`）。
- opencodeの設定を `~/dotfiles/opencode` からsymlinkしている場合、書き込みはsymlink先（dotfiles側）に入るのでそのままコミットすればよい。`opencode.jsonc`（コメント付き）の場合はjqで読めないため、opencodeだけ手で追記する。
- Clineのパスは拡張のバージョンで変わることがあるので、存在確認してから実行する。
- VS Code独自の `mcp.json`（`servers`キー）は公式に旧形式扱いのため使わず、Copilot Globalに寄せる。

## 4. 手順

### 4-1. 前提ツール

```bash
# jq
brew install jq            # macOS
sudo apt install jq        # Debian / Ubuntu
sudo dnf install jq        # Fedora / RHEL

# Node.js 20以上（nvm / mise / asdf / volta / nodebrew / Homebrew / OSパッケージ のどれでも可）
node -v
```

### 4-2. 起動ラッパーを作る

`~/dotfiles/bin/mcp-egov-law`

```bash
#!/usr/bin/env bash
# e-Gov法令 MCPサーバー起動ラッパー（全ツール共通の入口 / macOS・Linux共通）
# GUIアプリ（Claude Desktop等）はログインシェルのPATHを継承しないことがあるため、ここでNodeを解決する
set -euo pipefail
PKG="@codeagentjp/egov-law-mcp"
VERSION="${EGOV_LAW_MCP_VERSION:-0.2.0}"   # 導入時に `npm view $PKG version` で確認してピン留め

# よく使われるNodeの置き場所を前置する（存在するものだけ）。
# 該当しない環境では NODE_BIN_DIR=/path/to/node/bin を設定すれば最優先で使う。
for p in \
  "$HOME/.local/share/mise/shims" \
  "$HOME/.asdf/shims" \
  "$HOME/.volta/bin" \
  "$HOME/.nodebrew/current/bin" \
  /opt/homebrew/bin /home/linuxbrew/.linuxbrew/bin /usr/local/bin \
  "${NODE_BIN_DIR:-}"; do
  [ -n "$p" ] && [ -d "$p" ] && PATH="$p:$PATH"
done
# nvm: インストール済みの最新版を使う
NVM_ROOT="${NVM_DIR:-$HOME/.nvm}"
if [ -d "$NVM_ROOT/versions/node" ]; then
  v=$(ls -d "$NVM_ROOT"/versions/node/v* 2>/dev/null | sort -V | tail -1 || true)
  [ -n "$v" ] && PATH="$v/bin:$PATH"
  [ -n "${NODE_BIN_DIR:-}" ] && PATH="$NODE_BIN_DIR:$PATH"
fi
export PATH

command -v npx >/dev/null || { echo "mcp-egov-law: npx が見つかりません。NODE_BIN_DIR を設定してください" >&2; exit 127; }
exec npx -y "${PKG}@${VERSION}" "$@"
```

Nodeが上のどこにも無い環境では、`NODE_BIN_DIR` に `node` のあるディレクトリを入れて使う（`dirname "$(command -v node)"` で確認できる）。

```bash
chmod +x ~/dotfiles/bin/mcp-egov-law
npm view @codeagentjp/egov-law-mcp version   # 最新版を確認し、VERSIONを書き換える
```

### 4-3. サーバー定義を書く

`~/dotfiles/mcp/servers.json`（`@HOME@` は sync 時に実際のホームパスへ置換される。JSONは `~` を展開しないため）

```json
{
  "mcpServers": {
    "egov-law": {
      "command": "@HOME@/dotfiles/bin/mcp-egov-law",
      "args": []
    }
  }
}
```

### 4-4. 同期スクリプトを置く

`~/dotfiles/scripts/mcp-egov-law-sync.sh`

```bash
#!/usr/bin/env bash
# ~/dotfiles/mcp/servers.json を正として、各ツールのMCP設定へ反映する（macOS・Linux共通）
#   使い方: mcp-egov-law-sync.sh [--dry-run] [tool...]
#   tool: claude-code claude-desktop gemini copilot opencode cline
#   tool省略時: 設定ファイル（Claude Codeは claude コマンド）が既に存在するツールだけに反映する
set -euo pipefail
DOTFILES="${DOTFILES:-$HOME/dotfiles}"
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
    opencode)       echo "$XDG_CONFIG/opencode/opencode.json" ;;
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

SERVERS=$(sed "s|@HOME@|$HOME|g" "$SRC" | jq '.mcpServers')

# 既存ファイルの指定キー配下へサーバー定義をマージ（他の設定は保持・バックアップ作成）
merge() { # $1=file $2=jq-path $3=servers-json
  local f="$1" path="$2" s="$3" cur out
  cur=$( [ -s "$f" ] && cat "$f" || echo '{}' )
  out=$(jq --argjson s "$s" "$path = (($path // {}) + \$s)" <<<"$cur")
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
    merge "$(config_path "$t")" '.mcp.servers' \
      "$(jq 'map_values({type:"local", command:([.command] + (.args // [])), environment:(.env // {})})' <<<"$SERVERS")" ;;
  *) echo "unknown tool: $t" >&2 ;;
esac; done
```

### 4-5. 反映する

```bash
chmod +x ~/dotfiles/scripts/mcp-egov-law-sync.sh
~/dotfiles/scripts/mcp-egov-law-sync.sh --dry-run          # 書き込まずに結果を表示（対象ツールも表示される）
~/dotfiles/scripts/mcp-egov-law-sync.sh                    # 設定ファイルが既にあるツールへ反映
~/dotfiles/scripts/mcp-egov-law-sync.sh opencode           # 名前を指定すると、設定ファイルが無くても新規作成して反映
```

反映後、Claude Desktop・VS Codeは再起動する。

### 4-6. コミット

```bash
cd ~/dotfiles
echo '*.bak.*' >> .gitignore
git add .gitignore mcp/servers.json bin/mcp-egov-law scripts/mcp-egov-law-sync.sh docs/20261202-egov-law-mcp.md
git commit -m "Add e-Gov law MCP server with shared sync script"
```

## 5. 動作確認とトラブルシュート

### 単体起動の確認

```bash
~/dotfiles/bin/mcp-egov-law   # 起動して入力待ちになればOK（Ctrl-Cで終了）
```

### 各ツールでの確認

| ツール | 確認方法 |
|---|---|
| Claude Code | `claude mcp list`（egov-law が Connected）、セッション内で `/mcp` |
| Claude Desktop | 再起動後、入力欄のツール一覧に egov-law が出る |
| Gemini CLI | `gemini mcp list`、セッション内で `/mcp` |
| Copilot | VS Code の「MCP: List Servers」、Copilot CLI で `/mcp` |
| opencode | `opencode mcp list` |
| Cline | Cline パネルの MCP Servers 画面 |

試すプロンプト例: 「民法709条の条文を出典URL付きで」「個人情報保護法を2023年4月1日時点で検索して」

### よくある問題

- **GUIアプリだけ起動しない**: GUIアプリはログインシェルのPATHを継承しないことがある（macOSでは常に、Linuxではデスクトップ環境次第）。ターミナルで `env -i HOME=$HOME PATH=/usr/bin:/bin ~/dotfiles/bin/mcp-egov-law` を実行し、`npx が見つかりません` と出たら `NODE_BIN_DIR` を設定するか、ラッパーの候補パスに追加する。
- **`npx` がプロキシ等で取得できない**: npmのレジストリに届くか `npm view @codeagentjp/egov-law-mcp version` で確認する。
- **初回が遅い／タイムアウト**: 初回は npx のダウンロードが入る。一度ターミナルでラッパーを起動してキャッシュさせる。
- **JSONが壊れた**: `mcp-egov-law-sync.sh` が作る `*.bak.<日時>` から戻す。
- **opencodeで認識されない**: バージョンによって `mcp` 直下にサーバーを並べる旧形式の場合がある。`opencode mcp list` で出なければ、`opencode mcp add --global` で一度登録し、生成された形に合わせて sync の opencode 行を直す。
- **条文の正確性**: MCPの出力は参照用。重要な用途では、返ってきた e-Gov URL で原文を確認する。

## 6. 運用

- **バージョン更新**: `npm view @codeagentjp/egov-law-mcp version` で確認 → ラッパーの `VERSION` を書き換えてコミット。各ツールの設定は触らなくてよい。
- **別マシンへの展開**: macOS・Linuxとも `git pull` → `~/dotfiles/scripts/mcp-egov-law-sync.sh`。そのマシンにある設定ファイルだけに反映される。セットアップスクリプト（`setupscript/` 等）があれば最後に1行足しておく。
- **サーバー追加**（例: kannkyo版を併用）: `servers.json` に1エントリ足して sync を再実行するだけ。

  ```json
  "e-gov-law-full": {
    "command": "npx",
    "args": ["-y", "github:kannkyo/e-gov-law-mcp#<コミットSHA>"]
  }
  ```

  GitHub直参照は内容が予告なく変わるので `#<コミットSHA>` で固定する。GUIアプリから使う場合は egov-law と同様にラッパーを作る。

- **削除**: 同期はマージ（追加・上書き）だけで、削除はしない。`servers.json` から消したうえで、`claude mcp remove --scope user <name>` と各設定ファイルの該当エントリを手で消す。


## 7. 導入記録（2026-12-02, macOS）

この手順書から変えた点。4章のコードは当初案として残す。**実装は `bin/mcp-egov-law` `scripts/mcp-egov-law-sync.sh` `mcp/servers.json` `mise.toml` を正とする**。

- **パッケージ管理を npx から mise に変更**: `mise.toml` に `"npm:@codeagentjp/egov-law-mcp" = { version = "0.1.0", allow_low_downloads = true }` を書く。ラッパーは mise を探して `mise exec -C <dotfiles> -- egov-law-mcp` を実行するだけにした。Node の版も mise.toml で決まり、呼び出し元の cwd のプロジェクト設定の影響を受けない。Node のパス探索や `EGOV_LAW_MCP_VERSION` は廃止。GUIアプリで mise が見つからない場合は `MISE_BIN` を設定する。
- **版は 0.1.0**: 最新は 0.1.1（手順書の 0.2.0 は存在しない）。ただし mise（aube）のチェックに次の2点で弾かれた。
  - 週間DL数が55件でしきい値1000未満 → `allow_low_downloads = true` で許可（依存・installスクリプト無し、単一 .mjs、通信先は laws.e-gov.go.jp のみと確認済み）。
  - 0.1.0 には provenance があるのに 0.1.1 には無い（trust downgrade）→ 例外にはせず、provenance 付きの 0.1.0 に固定。0.1.1 の差分は URL 検証の強化（`..`/`//` の拒否、redirect 禁止、origin チェック）とタイムアウト値の検証だけ。provenance 付きの新しい版が出たら上げる。
- **API版**: 0.1.0/0.1.1 とも実装は e-Gov 法令API **v1**（`/api/1/`）を呼んでいる。1・2章の「API v2」「`asof`による時点指定」は、このパッケージには当てはまらない。
- **同期スクリプト名**: e-Gov法令MCP 用であることを明示するため `scripts/mcp-egov-law-sync.sh` にした。
- **servers.json のプレースホルダ**: `@HOME@/dotfiles` 固定ではなく `@DOTFILES@`（スクリプトの場所から解決）を使う。
- **opencode**: 実際のスキーマは `mcp.<name>` 直下（`mcp.servers` ではない）なので、そちらに書き `enabled: true` を付ける。`opencode.json` が無く `opencode.jsonc` がある場合はそちらへ書く（コメント付きでjqが読めなければ skip して警告）。
- **反映先**: claude-code / claude-desktop / opencode / cline。Cline の設定は `vscode-user/globalStorage`（gitignore 対象）にある。Gemini・Copilot は設定ファイルが無いため未反映。`vscode-user/mcp.json`（旧形式）は変更していない。
- **セットアップ**: `scripts/setup.sh` の最後（`mise install` の後）で同期スクリプトを実行するようにした。
- **バージョン更新**: 6章の「ラッパーの `VERSION` を書き換え」は「`mise.toml` の version を書き換えて `mise install`」に読み替える。

---

参考:

- e-Gov法令API Version 2 仕様: https://laws.e-gov.go.jp/api/2/swagger-ui/
- Claude Code MCP: https://code.claude.com/docs/en/mcp
- opencode MCP: https://opencode.ai/docs/mcp-servers/
- VS Code MCP設定リファレンス: https://code.visualstudio.com/docs/agents/reference/mcp-configuration
- Gemini CLI MCP: https://www.geminicli.com/docs/tools/mcp-server
