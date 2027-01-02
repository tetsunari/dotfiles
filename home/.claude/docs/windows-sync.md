# Windows 版 claude との同期

`scripts/sync-to-windows.sh` が WSL 側の `~/.claude` の知識層を Windows 側へ一方向でコピーする。
この `docs/` は送られないため、Windows 側からは dotfiles のファイルを読む。

## 同期しないファイル

`rules/wsl-operations.md` は、Windows 版 claude.exe から WSL を操作する際の知見を書いたもので、Windows 側だけに置く。
WSL 側では出番が無いため、WSL 側に存在しないのが正常である。

`rules/vault.md` と `skills/note-intake/` は、Vault（`~/vault`）を読み書きする PC だけに置く。Windows 版では Vault を扱わないため送らない。

## herdr・agent-browser は両側に同期する

Windows 版 claude でも以下の2点で `herdr` が動くため、**同期対象**とする。

| 対処 | 実体 |
|---|---|
| バイナリ | `%USERPROFILE%\.local\bin\herdr`（Git Bash 用 shim）。引数を `wsl.exe -d Ubuntu -- /home/linuxbrew/.linuxbrew/bin/herdr` へ転送する。WSL 側でシェルを起動しないためクォートが崩れない。`--cwd` の UNC パスのみ WSL パスへ変換 |
| ペイン文脈 | `~/.zshenv`（WSL側）の `WSLENV` に `HERDR_ENV:HERDR_WORKSPACE_ID:HERDR_TAB_ID:HERDR_PANE_ID` を追加し、`win-claude` 起動時に引き継ぐ |

shim は WSL 側 CLI をそのまま呼ぶだけなので、スキル本文は無改造で両側に使える
（二重保守は不要）。`~/.zshenv` の PATH 行が壊れると
shim も動かなくなる点は `rules/wsl-operations.md` と同じ。

`agent-browser` も同じ shim 方式で**同期対象**とする。
`%USERPROFILE%\.local\bin\agent-browser` が
`wsl.exe -d Ubuntu -- <WSL 側のホーム>/.local/share/mise/shims/agent-browser` へ転送し、
引数中の Windows 形式パス（`//wsl.localhost/...` / `C:/...` / `/c/...`）を WSL パスへ変換する。
mise の shim は PATH 非依存で解決できるため `zsh -ic` は不要（起動が約1.4秒速い）。

**現在、両側で個別保守が必要なファイルは無い。**
