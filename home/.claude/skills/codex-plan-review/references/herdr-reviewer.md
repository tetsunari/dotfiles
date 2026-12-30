# Herdr のペインに Codex を常駐させてレビューする

`codex-plan-review` と `codex-pr-review` が共用する。使う条件は各 `SKILL.md` の Step 2 に従う。
Herdr の操作の詳細は `herdr` スキルに従う。ここにはレビューで使う要点だけを書く。

```bash
herdr pane split --current --direction right --cwd "$PWD" --no-focus
herdr agent start reviewer --kind codex --pane <returned-pane-id>
herdr agent prompt reviewer "<レビュー依頼文>" --wait --timeout 180000
herdr agent read reviewer --source recent-unwrapped --lines 200
```

- **計画や差分の本文を依頼文に貼らない。** 計画はファイルのパスを渡して読ませ、差分は範囲（未コミットの変更・`<base>` との差分など）を伝えて Codex 自身に `git diff` を実行させる（ペインの cwd はリポジトリルート）。
  `agent prompt` の送信遅延はプロンプト長に比例して伸びる
- 追加の問いや再レビューは `herdr agent prompt reviewer "<追加指示>" --wait` を送るだけでよい（session id 不要）
- **起動直後の初回プロンプトは取りこぼすことがある**（実測: `agent prompt --wait` が
  成功を返したのに Codex の入力欄は空・Context 0% のまま）。送信後は必ず
  `agent read` で着弾を確認し、届いていなければ再送する
- 応答が読み切れない場合（alternate screen）は、Codex に Markdown ファイルへ
  書かせてパスだけ返させる。`herdr` スキルの読み取り節を参照
- Windows 版 claude から使う場合、`herdr` は Git Bash の shim
  （`~/.local/bin/herdr`）経由で WSL 側 CLI を叩く。`--cwd` の UNC パスは
  shim が WSL パスへ変換する。`HERDR_ENV` は `~/.zshenv` の `WSLENV` で伝搬させている
- レビュー終了後、**自分が作ったペインのみ**を閉じる
