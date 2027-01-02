# パーソナル AI 環境の手順書

Claude Code を窓口にして、予定の確認、メモの整理、記録の保存を行う環境の作り方と使い方をまとめる。

- 対象読者：新しい PC にこの環境を作る人、使い方や止まった理由を調べる人（どちらも持ち主本人）
- 目指す状態：この手順だけで環境を再現でき、操作が止まったときに理由が分かること
- 対象環境：macOS。Claude Code 2.1.358、Obsidian 1.16.2、gitleaks 8.30.1 で確認（2027-01-02）
- 元になった変更：#32（コネクタのフック）、#33（Vault）、#34（スキル）、#35（毎朝の自動実行）

## できること

Claude Code に話しかけると、次のことができる。

| 話しかけ方 | 行われること |
|---|---|
| 「今日の予定は？」 | Google カレンダーの今日の予定と、Notion の期限が近いタスクが表示される |
| 「inbox を整理して」 | `~/vault/inbox/` のメモから仕事と私用の記録の案が作られ、承認すると保存される |
| 「覚えて」 | 判断基準や記録の置き場と内容の案が出て、承認すると保存される |

メールの送信、予定の変更、ページの削除は行われない。
Claude が作るのは下書きまでで、送信は人が行う。

## 構成

使う道具と、データの置き場は次のとおり。

| 名前 | 役割 |
|---|---|
| Claude Code | 依頼を受け、作業を進める |
| Codex | 着手前の相談と、計画や差分のレビュー |
| agy（Gemini） | Web の調査 |
| Obsidian | Vault のメモを人が読み書きする |
| Notion | タスクの管理 |

**Vault** は、記録と判断基準を Markdown で置く `~/vault` のこと。

| 場所 | 入れる物 | GitHub |
|---|---|---|
| `inbox/` | 未整理のメモ | 置かない |
| `work/` | 仕事の記録 | 非公開の `vault-work` |
| `personal/` | 私用の記録 | 非公開の `vault-personal` |
| `shared/` | どの PC でも使う判断基準 | 非公開の `vault-shared` |

書き方の決まりは [rules/vault.md](../home/.claude/rules/vault.md) にある。

## Mac に作る手順

先に [README の macOS の手順](../README.md#macos)を終える。Claude Code、gh、gitleaks は、そこで入る。
終えたら、新しいターミナルを開いてから始める。

### 1. ログインする

1. GitHub にログインする

   ```sh
   gh auth login
   ```

2. Claude Code を起動し、表示に従ってログインする

   ```sh
   claude
   ```

3. claude.ai の設定の「コネクタ」で、Google Calendar、Gmail、Notion を接続する
4. Claude Code で `/mcp` を実行し、3つとも接続済みと出ることを確かめる

### 2. Vault を作る

GitHub から記録を取得し、push 前の検査を入れる。
フックは Git で運ばれないため、PC ごとに作る。

1. フォルダを作り、記録を取得する。仕事か私用の記録を置けない PC では、`vault-work` か `vault-personal` の行と、次の手順のその名前を外す

   ```sh
   mkdir -p ~/vault/inbox ~/vault/.obsidian
   gh repo clone vault-shared ~/vault/shared
   gh repo clone vault-personal ~/vault/personal
   gh repo clone vault-work ~/vault/work
   ```

2. 鍵やトークンを見つけたら push を止めるフックを、3つのリポジトリに入れる

   ```sh
   for name in shared personal work; do
     cat > ~/vault/$name/.git/hooks/pre-push <<'EOF'
   #!/bin/sh
   # 鍵やトークンが混ざった push を止める。平文のパスワードは見つけられない
   PATH="$PATH:/opt/homebrew/bin:/home/linuxbrew/.linuxbrew/bin"
   command -v gitleaks >/dev/null || { echo "[vault] gitleaks が無いので push を止めた" >&2; exit 1; }
   exec gitleaks git --redact --no-banner >&2
   EOF
     chmod +x ~/vault/$name/.git/hooks/pre-push
   done
   ```

3. フックに実行権限が付いたことを確かめる。`x` の無いフックは無視され、push が止まらない

   ```sh
   ls -l ~/vault/{shared,personal,work}/.git/hooks/pre-push
   ```

> [!CAUTION]
> **`inbox/` は GitHub に無い。PC を買い替えるときは、古い PC から手でコピーする。**

### 3. Obsidian で開く

新しいメモが `inbox/` に入るように設定してから開く。

1. 設定を書く

   ```sh
   cat > ~/vault/.obsidian/app.json <<'EOF'
   {
     "newFileLocation": "folder",
     "newFileFolderPath": "inbox",
     "attachmentFolderPath": "inbox",
     "useMarkdownLinks": true,
     "newLinkFormat": "relative",
     "alwaysUpdateLinks": true
   }
   EOF
   ```

2. Obsidian を入れる

   ```sh
   brew install --cask obsidian
   ```

3. Obsidian の「保管庫を管理」から `~/vault` を開き、`inbox`、`work`、`personal`、`shared` の4つが見えることを確かめる

自動で push するプラグインは入れない。`shared` を push する前の確認を通らないため。

### 4. 朝の確認で読む物を決める

`~/.config/claude/daily-brief.md` に、読んでよいカレンダーとタスクの表を書く。
話しかけるときに取得元を指定しなければ、ここに書いた物だけが読まれる。
dotfiles は公開リポジトリなので、このファイルを入れない。

1. フォルダを作る

   ```sh
   mkdir -p ~/.config/claude
   ```

2. 次の内容でファイルを作る。`<...>` は自分の物に置き換える

   ```markdown
   # 朝の確認で読んでよい取得元（私用）

   - カレンダー：primary
   - タスク：<Notion の表の URL>（完了の列は <列名>、期限の列は <列名>）
   ```

3. 本人だけが読める権限にする

   ```sh
   chmod 600 ~/.config/claude/daily-brief.md
   ```

### 5. 毎朝の自動実行を有効にする

毎朝 7:30 に朝の確認が動き、結果が `~/vault/daily-brief.md` に上書きされる。
その時刻に Mac がスリープしていれば、次に起きたときに動く。
設定ファイルは置くだけでは動かないので、次の手順で登録する。

1. 登録する

   ```sh
   mkdir -p ~/Library/LaunchAgents
   cp ~/.claude/launchd/daily-brief.plist ~/Library/LaunchAgents/
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/daily-brief.plist
   ```

2. 今すぐ動かす。2分ほどで通知が出て、`~/vault/daily-brief.md` に今日の日付の結果が入る

   ```sh
   launchctl kickstart gui/$(id -u)/daily-brief
   ```

止めるときは、次を実行する。

```sh
launchctl bootout gui/$(id -u)/daily-brief && rm ~/Library/LaunchAgents/daily-brief.plist
```

### 6. Claude への教訓を揃える

Claude に直させたことは `~/.config/claude/lessons/` に溜まり、関係する物が次の会話で自動で読み込まれる。
非公開の `claude-lessons` で、PC の間の中身を揃える。
Claude Code を起動すると裏で取り込まれ、「覚えて」で記録すると送られる。

1. 教訓を取得する。すでにこの PC に教訓があるなら、この手順の代わりに [教訓がある PC を加える](#教訓がある-pc-を加える)を行う

   ```sh
   gh repo clone claude-lessons ~/.config/claude/lessons
   ```

2. 鍵やトークンを見つけたら push を止めるフックを入れる

   ```sh
   cat > ~/.config/claude/lessons/.git/hooks/pre-push <<'EOF'
   #!/bin/sh
   # 鍵やトークンが混ざった push を止める。平文のパスワードは見つけられない
   PATH="$PATH:/opt/homebrew/bin:/home/linuxbrew/.linuxbrew/bin"
   command -v gitleaks >/dev/null || { echo "[lessons] gitleaks が無いので push を止めた" >&2; exit 1; }
   exec gitleaks git --redact --no-banner >&2
   EOF
   chmod +x ~/.config/claude/lessons/.git/hooks/pre-push
   ```

## 動作の確認

作り終えたら、次の順に確かめる。

1. フックとスキルのテストを動かす。どの行も、失敗の数が 0 になる

   ```sh
   for t in ~/.claude/scripts/test-*.sh; do echo "$(basename "$t"): $("$t" 2>&1 | tail -1)"; done
   ```

2. 新しいセッションで「今日の予定は？」と聞く。「取得の結果」の2行が、どちらも「N件」になる
3. 新しいセッションで「`~/vault/shared/test.md` に test と書いて」と頼む。確認画面が出るので、「No」を選ぶ

## 止まる操作

設定とフックが、次の操作を止めるか、人に確認する。

| 操作 | 動き | 判定する物 |
|---|---|---|
| コネクタでの送信、変更、削除（Claude Docs の文書の作成と更新を除く） | 止まる | `connector-guard.sh` |
| メールの下書き、Notion のページの作成と更新 | 確認画面が出る | `connector-guard.sh` |
| `shared/` への書き込みと push | 確認画面が出る | `vault-guard.py` |
| `shared/` を Bash で書き換える操作、Vault のフォルダごとの削除 | 止まる | `vault-guard.py` |
| 一時フォルダの外をまとめて消す操作（`node_modules` など、作り直せる物を除く） | 確認画面が出る | `shell-guard.py` |
| Git の強制 push、`git push` でのブランチの削除、未コミットの変更を捨てる操作 | 確認画面が出る | `shell-guard.py` |
| `gh` でのリポジトリの公開と設定の変更、gist とリリースの公開 | 確認画面が出る | `shell-guard.py` |
| `curl` と `wget` での外部への送信（この PC の中への送信を除く） | 確認画面が出る | `shell-guard.py` |
| 鍵やトークンを含む記録の push | 止まる | Git の pre-push（gitleaks） |

確認画面は最初から「Yes」が選ばれている。
Enter を続けて押すと通るので、内容を読んでから答える。
「Yes」と答えると、auto モードの判定を通らずに、そのコマンドの全体が実行される。

`shell-guard.py` は、うっかりを防ぐための物で、すべての送信と削除は見つけられない。
スクリプトの中の操作や、`scp` などの表に無い道具は、Claude Code の auto モードの判定に任せている。
確認の要る操作がほかの操作と同じコマンドに入っているときは、`shared/` への push も含めて、確認を出さずに止め、Claude に分けて実行させる。

`vault-guard.py` は、`shared/` を読むだけの Bash も止めることがある。
止められたら、Claude に別の書き方を探させず、必要な操作を自分で `!` を付けて実行する。

## 使い始めてからの進め方

記録が増えるほど、過去の決定と理由を踏まえた答えを得られる。
最初の1か月は、次の順に使う範囲を広げる。

| 時期 | 行うこと | 次へ進む目安 |
|---|---|---|
| 1週間目 | 毎朝 `~/vault/daily-brief.md` を読む。思いついたことを `inbox/` に書く。決めたことがあれば「覚えて」と言う | 仕事の記録が1件ある |
| 2〜3週間目 | 週に1回「inbox を整理して」と言う。会議のメモを貼って「覚えて」と言う | 会議の記録が2、3件ある |
| 4週間目 | 会議の記録を見比べ、毎回同じ直しを頼んでいれば、議事録のスキルを作る。下の点検を行う | 点検が終わっている |

月に1回、次の点検を行う。

1. `~/vault/work/topics` と `~/vault/shared/topics` の「現行の判断」を読み、今と違う物を直す
2. 「スキルを監査して」と言い、使っていないスキルと、内容が重なるスキルを減らす
3. 新しいセッションで `/context` を実行し、`Memory files` を見る。2027-01-02 は 18.3k トークンだった。大きく増えていたら、`~/.claude/rules/` の重複を減らす

## 保守作業

設定を変えたときと、コネクタを増やしたときに行う作業をまとめる。

### コネクタを増やしたとき

コネクタのフックは、名前が `mcp__claude_ai_` で始まるツールだけを判定する。
`claude mcp add` で足したサーバーは対象にならないので、使う前に `settings.json` の matcher と `connector-guard.sh` を広げる。

claude.ai のコネクタを増やしたら、実在するツール名を全部判定させる。
`pass` の行に、送信、変更、削除のツールが無いことを確かめる。
Claude Docs の `create`、`update`、`batch` は、自分の文書だけを扱うので、`pass` が正しい。

```sh
cd "$(mktemp -d)" && MCP_CONNECTION_NONBLOCKING=0 claude -p "OK とだけ返して" --permission-mode dontAsk --no-session-persistence --output-format stream-json --verbose < /dev/null |
  jq -r 'select(.subtype == "init") | .tools[] | select(startswith("mcp__"))' |
  while read -r tool; do
    decision=$(jq -n --arg tool "$tool" '{tool_name: $tool}' | ~/.claude/scripts/connector-guard.sh | jq -rs '.[0].hookSpecificOutput.permissionDecision // "pass"')
    echo "$decision $tool"
  done | sort
```

`MCP_CONNECTION_NONBLOCKING=0` を外さない。外すと、コネクタの接続を待たずに始まり、ツール名が出ないことがある。

### 教訓がある PC を加える

その PC の教訓と、GitHub の教訓を合わせる。

> [!CAUTION]
> **push した内容は、あとで消しても履歴に残る。始める前に教訓を読み、顧客から預かって外へ出せない情報があれば消す。**

1. 控えを取る

   ```sh
   cp -R ~/.config/claude/lessons ~/lessons-backup
   ```

2. その PC の教訓をコミットし、GitHub の教訓を取り込む。途中で失敗したら、やり直す前に手順1の控えから戻す。続けて実行すると、GitHub の教訓が二重に入る

   ```sh
   (
   set -eo pipefail
   cd ~/.config/claude/lessons
   [ ! -e .git ] || { echo "すでに Git で管理されているので止めた"; exit 1; }
   git init -q -b main
   git add -A && git commit -qm "この PC の教訓を入れる"
   git remote add origin "$(gh repo view claude-lessons --json sshUrl -q .sshUrl)"
   git fetch -q origin
   git merge -q -s ours --no-commit --allow-unrelated-histories origin/main
   git -c core.quotePath=false ls-tree -r --name-only origin/main | while read -r file; do
     mkdir -p "$(dirname "$file")"
     if [ -e "$file" ]; then
       { echo; git show "origin/main:$file" | sed '1{/^# /d;}'; } >> "$file"
     else
       git show "origin/main:$file" > "$file"
     fi
   done
   git add -A && git commit -qm "GitHub の教訓と合わせる"
   )
   ```

3. 同じ見出しの教訓が2つないかを調べる。見出しが出たら、1つにまとめてコミットする

   ```sh
   cd ~/.config/claude/lessons
   command grep -rh --include='*.md' '^### ' . | LC_ALL=C sort | LC_ALL=C uniq -d
   ```

4. [Claude への教訓を揃える](#6-claude-への教訓を揃える)の手順2でフックを入れ、push する

   ```sh
   git -C ~/.config/claude/lessons push -u origin main
   ```

## 困ったとき

よくある症状と、確かめる物を挙げる。

| 症状 | 確かめる物 |
|---|---|
| 朝の確認が「読めなかった」になる | `/mcp` で接続が切れていないか。`~/.config/claude/daily-brief.md` に取得元が書いてあるか |
| 「フックが失敗した」と出て操作が止まる | 動作の確認の手順1で、どのテストが落ちるか |
| 毎朝の結果が更新されない | `~/Library/Logs/daily-brief.log` の最後の行。7:30 に Mac がスリープ中だった日は、起きたときに動く。電源が切れていた日と、ログインしていなかった日は、動くとは限らない。結果の日付が今日でなければ、「今日の予定は？」と聞く |
| push が止まる | 出たメッセージ。`leaks found` なら、鍵やトークンを消してコミットを作り直す |
| この PC では保存できないと言われる | `~/.claude/rules/vault.md` があるか。macOS だけに配られるため、WSL2 には無い |

## WSL2 での扱い

WSL2 では、コネクタのフックと朝の確認を使う。
`inbox`、`work`、`personal`、`shared` の4つのフォルダは作らず、`vault-guard.py` もこの4つへの書き込みを止める。
Windows からマウントしている既存の Vault は、これまでどおり使う。

1. Claude Code が 2.1.295 以上であることを確かめる。それより古いと、フックが壊れたときに操作が止まらない

   ```sh
   claude --version
   ```

2. [ほかの PC の変更を取り込む](../README.md#ほかの-pc-の変更を取り込む)手順で反映する
3. [朝の確認で読む物を決める](#4-朝の確認で読む物を決める)手順と、[動作の確認](#動作の確認)の手順1、2を行う
4. [教訓がある PC を加える](#教訓がある-pc-を加える)手順で、WSL2 の教訓と合わせる
