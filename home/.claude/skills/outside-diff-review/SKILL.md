---
name: outside-diff-review
description: |
  レビューの前に、差分の外（ほかの PR・MR とのぶつかり、差分の外に古いまま残る名前、
  マージの設定と main の CI）を調べる時は必ずこのスキルを使う。
  「差分の外を見て」「ほかの PR とぶつからないか」「マージできるか確かめて」と言われた時、
  および /code-review・codex-pr-review の前に起動する。
  結果はファイルに書き出し、後のレビューの入力にする。
allowed-tools: Read, Bash, Grep, Glob
---

# 差分の外を見る

差分だけを入力にしたレビューは、ほかの PR・MR とのぶつかり・差分の外に古いまま残る名前・マージできない設定に気づけない。このスキルで先に調べ、結果を後のレビュー（`/code-review`・`codex-pr-review`）に渡す。

プロジェクトに同じ目的の手順があれば、そちらを優先する。

## 失敗の扱い

コマンドが失敗したら、「何も無かった」と読まずに止めて報告する。失敗は終了コードが 0 でないとき。ただし `git grep`（見つからないと 1）と `git merge-tree`（ぶつかると 1）は 0・1 が正常で、2 以上が失敗。API の結果は、ファイルに取ってから終了コードを見て、そのあとで `jq` に渡す（パイプにすると、API が落ちても終了コードが 0 になる）。

## 0. ホスティングを決める

`git remote get-url origin` で決める。GitHub なら `gh`、GitLab なら `glab` を使う。どちらも使えなければ、1 と 3 は「未確認」として 2 だけ行う。

## 1. ほかの PR・MR とぶつからないか

```bash
list=$(mktemp)
# GitHub
gh pr list --state open --limit 100 --json headRefName > "$list" || { echo "gh が失敗した"; exit 1; }
jq -r '.[].headRefName' "$list"
# GitLab
glab mr list --per-page 100 --output json > "$list" || { echo "glab が失敗した"; exit 1; }
jq -r '.[].source_branch' "$list"
```

- 自分のブランチは除く。何も出なければ 1 を飛ばす
- 100件ちょうど返ったら、調べきれていないと報告する

出たブランチごとに:

```bash
git fetch origin <相手のブランチ> || { echo "fetch が失敗した"; exit 1; }
git merge-tree --write-tree --name-only HEAD origin/<相手のブランチ>
```

終了コードが 1 ならぶつかる。ぶつかるファイルと相手の PR・MR の番号を結果に書く。どちらを先に入れるかは人が決める。

## 2. 足した・変えた名前が、差分の外に古いまま残っていないか

`git fetch origin <main のブランチ>`（失敗したら止める）のあと、差分から名前を拾う（ビルドのターゲット・環境変数・ファイルのパス・依存とツールの版・スクリプトの名前）。名前は `-F` で文字どおりに探す（`.` などを正規表現にしない）。

```bash
# 消した・変えた前の名前：この差分を当てたあと（HEAD）と、1 で出た相手のブランチで探す
git grep -F -n -e '<古い名前1>' -e '<古い名前2>' HEAD
git grep -F -n -e '<古い名前1>' -e '<古い名前2>' origin/<相手のブランチ>
# 足したものが頼る名前：main で探す
git grep -F -n -e '<頼る名前>' origin/<main のブランチ>
```

- 消した・変えた名前を、手順書・設定ファイル・CI の定義・テストがまだ使っていないか（main で探すと、この差分で直した箇所まで出るので、HEAD で探す）
- 足したもの（ビルドのターゲットなど）が、まだ main に無いものに頼っていないか
- 環境変数を見るテストが、その変数の無い CI で SKIP になっていないか

## 3. マージできるか

マージの設定と、main の最新の CI を取る。

```bash
f=$(mktemp)
# GitHub（ブランチ保護。権限が無ければ「未確認」）
gh api "repos/{owner}/{repo}/branches/<main のブランチ>/protection" > "$f" \
  && jq '.required_status_checks' "$f" \
  || echo "設定: 未確認（保護が無い、または読む権限が無い）"
gh run list --branch <main のブランチ> --limit 1 --json conclusion,headSha,databaseId
# GitLab
glab api "projects/<パスを %2F でつないだもの>" > "$f" || { echo "glab が失敗した"; exit 1; }
jq '{merge_method, squash_option, only_allow_merge_if_pipeline_succeeds}' "$f"
glab api "projects/<同上>/pipelines?ref=<main のブランチ>&per_page=1" > "$f" || { echo "glab が失敗した"; exit 1; }
jq '.[0] | {id, status, sha}' "$f"
```

- CI の成功が必須なら、このブランチの CI の定義で、PR・MR のときに1つ以上ジョブが動くか
- 差分が CI にジョブを足す・動く条件を変えるなら、そのジョブが main や、関係の無いほかの PR・MR で落ちないか。落ちると全員が止まる
- main の最新の CI が落ちていれば、落ちたジョブのログから原因を読み、その原因がこの差分にも残るかを見る。分からなければ「未確認」

## 結果の書き出し

`mktemp` で作ったファイルに、次の形で書き、パスを返す。後のレビューには、このファイルを入力として渡す（`codex-pr-review` は Step 2.5 のプロンプトで、`/code-review` には依頼文にパスを書いて読ませる）。

```markdown
## ぶつかり
- <相手の PR・MR の番号>: <ぶつかるファイル>（無ければ「開いているほかの PR・MR は無い」）

## 差分の外に残る名前
- <名前>: <ファイル:行>（無ければ「該当なし」）

## マージできるか
- 設定: <必須の CI など>
- main の CI: <状態>（落ちていれば、原因とこの差分に残るか）
```

指摘ごとに `ファイル:行` を付ける。確かめられなかったものは「未確認」と書き、「無い」と書かない。
