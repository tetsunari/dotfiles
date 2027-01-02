# Claude Code 設定ハーネス

- **言語**: Japanese
- **文字コード**: UTF-8

---

## セッション運用

コンテキストが 200k トークンを超えると読み込み単価が割増になり、かつ全履歴が毎ターン
再送されるため使用量がターン数の二乗で増える。長く続けるほど不利になる。

- 作業の区切りごとに `/clear` する。「まだ入るから」で続けない
- 200k 接近時、または作業フェーズが変わる時は `handoff` スキルで引き継ぎ文書を書き、
  新セッションで再開する（既存成果物は参照に留め、機密は伏せる）
- 現在の消費は `/context`、全体の使用量は `/usage` で確認する
- ツール出力の抑制は `rules/delegation.md` の「コンテキスト保護のための委譲」を参照

---

## agents/

エージェント定義は `~/.claude/agents/*.md`。一覧と用途は Claude Code が
「Available agent types」として自動注入するため、ここには重複して書かない。
委譲の判断基準は `rules/delegation.md` を参照。

---

## Windows 版 claude との同期

`scripts/sync-to-windows.sh` で送る。`herdr`・`agent-browser` を Windows 側で動かす仕組みと、
同期しないファイルは dotfiles の `home/.claude/docs/windows-sync.md` に書いてある。

---

## Vault（`~/vault`）

`inbox/`・`work/`・`personal/`・`shared/` は、`rules/vault.md` がある PC だけで読み書きする。無い PC（WSL2・Windows 版）では、頼まれても保存せず、そのことを伝える。WSL2 の `~/vault` にある日記・MTG・レビューは、今までどおり使う。

---

## Codex の共通指示（`~/.codex/AGENTS.md`）

Codex は `~/.claude/rules` を読まない（AGENTS.md に別ファイルを読み込む仕組みが無い）。
事前相談・レビュー役に要る部分だけを `~/.codex/AGENTS.md` に本文で書いてある。
次の rules を直したら、`~/.codex/AGENTS.md` の対応する節も直す。

| rules | `~/.codex/AGENTS.md` の節 |
|---|---|
| `trinity-development.md` の Codex の役割 | 役割 |
| `delegation.md` の「コードレビュー」 | 指摘の書き方・見る観点 |
| `core-principles.md`・`ponytail.md` | 見る観点 |
| `writing.md` | 文章 |
| `agent-security.md` の個人情報・`trinity-development.md` の機密情報保護 | 機密 |

Windows 版 codex へは `scripts/sync-to-windows.sh` が一緒に送る。
