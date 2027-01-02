# Vault（~/vault）の読み書き

業務と私生活の記録・判断基準・調べたことの置き場。
Claude への訂正と教訓は `~/.config/claude/lessons/`、勉強のノートは `~/Program/knowledge-vault` に置く。

**この行がある間は、業務データを Vault のどこにも書かない。** 仕事の記録を頼まれたら、会社の許可待ちで保存できないと伝える。下の仕事の手順は、許可が出てユーザーがこの行を消してから使う。

## 置き場

| 場所 | 入れる物 | 外への送信 |
|---|---|---|
| `inbox/` | 未整理。書式は自由 | しない |
| `work/` | 仕事。仕事か私用か迷った物もここ | しない（push は失敗する） |
| `personal/` | 私用の記録 | 非公開の GitHub |
| `shared/` | どの PC でも使う判断基準と、実際に使って分かった技術のまとめ | 非公開の GitHub |

`records/<年>/` は1件1ファイルで、後から書き換えない。`topics/` は1テーマ1ページ、`principles/` は判断基準、`drafts/` は下書き。
パスワード、トークン、認証情報はどこにも書かない。push 前の gitleaks は、平文のパスワードを見つけない。

## 読む

判断基準や過去の記録が要る作業では、先に `git -C ~/vault/shared pull --ff-only` を実行し、`work/` と `shared/` を別々に検索する。

1. `rg -e <語> -e <別の言い方> ~/vault/work/principles`（`shared/principles` も同じ）で、`summary:` の行から探す
2. 無ければ `topics/` を同じように探し、当たったページの「現行の判断」を読む
3. それも無ければ `topics/` と `records/` の本文へ広げる

`personal/` は、私用の依頼のときだけ読む。

## 書く

1. 書く先のリポジトリに未コミットか未送信の変更があれば、先にその差分を見せて扱いを決める
2. 同じテーマのページを `work/` と `shared/` で探す
3. 書く内容と場所を見せ、承認を得てから書く
   - 仕事：`work/records/<年>/YYYY-MM-DD_件名.md` に書き、`work/topics/` の同じテーマのページに1行と、記録への相対リンクを足す。`work/` に無ければ、`shared/` にあっても `work/` に作る
   - 私用：`personal/records/<年>/YYYY-MM-DD_件名.md` に書くだけ
   - 判断基準：`principles/` に書く。`work/` では、元の記録への相対リンクを付ける
4. コミットする。`personal/` と `shared/` は push する

`shared/` では次も守る。

- 書く前に pull し、失敗したら書かない
- 社外秘と私事は、内容を問わず書かない。ほかの場所へのリンクも書かない
- 変更は Edit と Write だけで行う。git は `git -C ~/vault/shared <サブコマンド>` を1つずつ実行する

## 書式

```markdown
---
type: record | theme | principle
summary: 1行の要約
date: YYYY-MM-DD
---
```

theme と principle は「現行の判断」「事例」「旧方針」の3節に分ける。方針が変わったら現行を上書きし、旧方針に日付と理由を残す。

## 渡さない

Vault の中身を agy と Codex に渡さない。事前相談・レビュー・推敲でも同じ。
