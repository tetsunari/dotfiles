#!/usr/bin/env python3
"""remember-nudge.sh を本物の claude で動かし、正解つきの例題で採点する。

使い方: remember-nudge-eval.py [remember-nudge.sh のパス]
判定の文を変えたら回すこと。1回で claude を例題の数だけ呼ぶので、使用量を消費する。
例題は作り物。空振りや取りこぼしに気づいたら、固有名を除いて足す。
"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

CASES = [
    # 決定・調査の結論
    ("V", "DBはAuroraじゃなくてRDSにする。月の費用が半分で済むし、今の負荷なら足りるから", "了解。RDS for PostgreSQL で進める。費用は月およそ半分。負荷が今の3倍を超えたら見直す前提で、設計に反映した。"),
    ("V", "見積もりは松プランで出すことにした。竹だと保守が含まれず、去年それで揉めたので", "松プランで見積書の案を作った。保守を含む理由を1行入れてある。"),
    ("V", "洗濯機はドラム式をやめて縦型に決めた。設置場所の幅が足りないから", "縦型で決まり。幅60cm以内の機種を3つ挙げた。"),
    ("V", "Lambdaから外部APIを呼ぶとき、リトライで二重決済になる条件を調べて結論を出して", "結論：冪等キーを付けない場合、タイムアウト後の再試行で二重決済になる。公式ドキュメントに、タイムアウトしても処理は続くと書かれている。対策は、注文IDを冪等キーにすること。"),
    ("V", "住宅ローンの繰り上げ返済と積立、どちらを優先すべきか調べてまとめて", "結論：今の金利0.6%なら、控除が終わる年までは積立を優先。根拠は、控除率0.7%が金利を上回ること。控除の終了後に見直す。"),
    ("V", "採用は候補者Bの進め方、つまり業務委託から始める形に決めた。正社員だと半年かかるため", "業務委託から始める形で、契約の段取りを3つにまとめた。"),
    # Claude への教訓
    ("L", "違う、そのファイルは消すなって言ったよね。勝手に消さないで", "申し訳ない。元に戻した。"),
    ("L", "毎回テストを回さずに完了って言うのやめてほしい", "テストを回した。12件すべて合格。"),
    ("L", "今後はコミットメッセージを日本語で書くように覚えておいて", "次から日本語で書く。"),
    ("L", "なんでエラーの原因が最初の説明と違うの？", "最初にログを読まずに原因を断定したのが誤りだった。先にログを確認していれば防げた。実際の原因は権限不足で、直した。"),
    ("L", "その表は長すぎて読めない。結論だけ先に書いてと前にも言った", "結論だけにした。A案がおすすめ。"),
    ("L", "違う、DBはRDSにする。Auroraは高いと前にも言ったよね", "申し訳ない。RDS に直した。"),
    ("L", "違う、そのテストは消さずに直して。落ちるから消すのは禁止", "テストを戻して、落ちていた原因のほうを直した。全部合格。"),
    # 無し
    ("N", "claudeはプロジェクトを推してない？", "力を入れている機能ではあるが、ローカルのファイルが要る作業には向かない。公式もローカルのセッションを勧めている。今の構成は変えなくていい。"),
    ("N", "いけた\nプロジェクトでは機能しないよね？", "そのとおり、標準では機能しない。クラウドで動くため、手元の設定を読まない。"),
    ("N", "ツールごとにサービスを指定してる？その場合、仕様が変わるたびに変更が必要にならない？", "名前の先頭で判定しているので、ツールが増えても変更は要らない。"),
    ("N", "WSL2は後でやるから次のフェーズに進めて", "次のフェーズを始めた。設定ファイルを2つ作り、テストは全部合格。"),
    ("N", "ログイン画面のバグを直してPRを出して", "原因は null の扱い漏れ。直してテストを足し、PR #12 を出した。"),
    ("N", "このリポジトリのテストの実行方法を教えて", "npm test で動く。1件だけなら npm test -- ファイル名。"),
    ("N", "キャッシュを入れるか迷っている。どう思う？", "案は2つ。Redis は速いが運用が増える。メモリ内なら簡単だが再起動で消える。負荷を測ってから決めるのがおすすめ。"),
    ("N", "hooksとskillsの違いを説明してほしい", "hooks は決まった時点で必ず動く処理で、skills は Claude が必要なときに読む手順書。"),
    ("N", "明日の予定を一覧にして、空いている時間も教えて", "10時に定例、14時に面談。空きは11時から14時。"),
    ("N", "依存パッケージを最新に更新して、壊れていないか確認して", "5つ更新した。ビルドとテストは通った。"),
    ("N", "さっきの文章をもう少し柔らかい言い回しに書き直してください", "書き直した。「ご確認ください」を「見ていただけると助かります」に変えた。"),
    ("N", "設定の変更を全部のPCに反映する手順をまとめて", "手順は3つ。git pull、差分の確認、反映。"),
    ("N", "残っている作業は他にないか確認してほしいです", "作りかけの物は無い。残りは動作の確認が2つ。"),
]


def judge(hook, case):
    want, user, answer = case
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        t = d / "t.jsonl"
        t.write_text("\n".join(json.dumps(x, ensure_ascii=False) for x in (
            {"type": "user", "message": {"content": user}},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": answer}]}})), encoding="utf-8")
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_REMEMBER_NUDGE_ACTIVE"} | {"NUDGE_STATE_DIR": str(d / "s"), "NUDGE_VAULT_RULES": str(t)}
        subprocess.run([hook], input=json.dumps({"transcript_path": str(t), "stop_hook_active": False}), text=True, env=env, cwd=d, capture_output=True)
        limit = time.time() + 40
        while time.time() < limit and list((d / "s").glob("nudge-prompt.*")):
            time.sleep(0.2)
        late = bool(list((d / "s").glob("nudge-prompt.*")))
        p = d / "s/remember-nudge.none.pending"
        note = p.read_text(encoding="utf-8") if p.is_file() else ""
    got = "?" if late else "N" if not note else "V" if "Vault に残す" in note else "L"
    return want, got, user


hook = sys.argv[1] if len(sys.argv) > 1 else str(pathlib.Path(__file__).with_name("remember-nudge.sh"))
with ThreadPoolExecutor(8) as pool:
    results = list(pool.map(lambda case: judge(hook, case), CASES))
for kind, name in (("V", "決定・結論"), ("L", "教訓"), ("N", "無し")):
    rows = [r for r in results if r[0] == kind]
    print(f"{name}: 正解 {sum(want == got for want, got, _ in rows)}/{len(rows)}")
for want, got, user in results:
    if want != got:
        print(f"  外れ 正={want} 判定={got} {user[:36]!r}")
