#!/usr/bin/env python3
"""PreToolUse(Bash) hook: 元に戻せない操作と外部への送信を、実行の前に人へ確認する

対象は、一時フォルダの外の再帰的な削除、Git の履歴や未コミットの変更を消す操作、GitHub の設定の変更、
curl と wget での送信。ルートとホームの削除は Claude Code 自身が止めるので、ここでは扱わない。
うっかりを防ぐための物で、スクリプトの中の操作と、ここに無い道具(scp、各言語の HTTP など)は見つけられない。
コマンドの読み取りは vault-guard.py の物を使う。
"""
import importlib.util
import json
import os
import re
import sys
import tempfile
from urllib.parse import urlsplit

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("vault_guard", os.path.join(os.path.dirname(os.path.realpath(__file__)), "vault-guard.py"))
vault_guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vault_guard)

TEMP = {os.path.realpath(p).lower() for p in ("/tmp", "/var/tmp", tempfile.gettempdir())}
LOCAL = {"localhost", "127.0.0.1", "::1", "0.0.0.0"}

REMOVE = "一時フォルダの外をフォルダごと消す。ゴミ箱に入らず、元に戻せない。消す場所と、要る物が無いことを確かめる"
REWRITE = "GitHub の履歴かブランチを、上書きするか消す。ほかの PC や人の変更が消えないことを確かめる"
DISCARD = "コミットしていない変更を捨てる。元に戻せない。残したい変更が無いことを確かめる"
GITHUB = "GitHub の設定を変えるか、内容を公開する。対象と、公開の範囲を確かめる"
SEND = "データを外部に送る。送る先と、送る内容に秘密や個人情報が無いことを確かめる"


def in_temp(path):
    """一時フォルダの中の、決まった場所。一時フォルダそのものと、その直下の一括指定は含めない"""
    return any(re.match(r"[^/*?]+(/|$)", path[len(t) + 1 :]) for t in TEMP if path.startswith(t + "/"))


def has_flag(words, short, *long):
    """-rf のようにまとめた短いオプションか、長いオプションがあるか"""
    return any(re.match(r"-[A-Za-z]*[%s]" % short, w) or w.split("=")[0] in long for w in words)


def read_options(words, takes_value):
    """オプションと値の組。-sXPOST は s と X=POST に分ける。takes_value は、値を取る短いオプションの文字"""
    found = {}
    for word, following in zip(words, words[1:] + [""]):
        if word.startswith("--"):
            name, equal, value = word[2:].partition("=")
            found[name] = value if equal else following
        elif word.startswith("-"):
            for index, letter in enumerate(word[1:], 2):
                found[letter] = word[index:] or following
                if letter in takes_value:
                    break
    return found


def sends_data(name, words):
    options = read_options(words, "AbcCdDeEFhHKmoPQrtTuUwxXyYz" if name == "curl" else "OoPeTtwQUaiADIRX")
    method = options.get("X" if name == "curl" else "method") or options.get("request", "GET")
    if method.upper() not in ("GET", "HEAD"):
        return True
    if name == "wget":
        return any(re.match(r"(post|body)-(data|file)$", o) for o in options)
    if "G" in options or "get" in options:  # データを URL に付けて読み取る
        return False
    return any(re.match(r"[dFT]$|data|json$|form|upload-file$", o) for o in options)


def is_local(words):
    """宛先がすべて、この PC の中か"""
    urls = [w for w in words if re.match(r"https?://", w) or re.match(r"(localhost|127\.0\.0\.1)[:/]", w)]
    hosts = [urlsplit(u if "://" in u else "http://" + u).hostname for u in urls]
    return bool(hosts) and all(h in LOCAL for h in hosts)


class Judge(vault_guard.Judge):
    def segment(self, words, writes):
        name, words = self.enter(words)
        args = words[1:]
        if name == "xargs" and "rm" in map(os.path.basename, args) and has_flag(args, "rR", "--recursive"):
            self.asked.append(REMOVE)
        elif name == "rm" and has_flag(args, "rR", "--recursive"):
            self.judge_removal([w for w in args if not w.startswith("-")])
        elif name == "find" and ("-delete" in args or ({"-exec", "-execdir"} & set(args) and "rm" in args)):
            places = []
            for word in args:
                if word.startswith("-"):
                    break
                places.append(word)
            self.judge_removal(places or ["."])
        elif name == "git":
            self.judge_git(self.git_command(words)[1])
        elif name == "gh":
            self.judge_gh(args)
        elif name in ("curl", "wget") and sends_data(name, args) and not is_local(args):
            self.asked.append(SEND)

    def judge_removal(self, targets):
        if any("$" in t or "`" in t or not in_temp(vault_guard.resolve(t, self.cwd)) for t in targets):
            self.asked.append(REMOVE)

    def judge_git(self, words):
        git, args = (words[0], words[1:]) if words else ("", [])
        if has_flag(args, "n", "--dry-run") and git in ("push", "clean"):
            return
        if git == "push":
            forced = has_flag(args, "fd", "--force", "--force-with-lease", "--delete", "--mirror", "--prune")
            if forced or any(re.match(r"[+:]", a) for a in args):
                self.asked.append(REWRITE)
        elif git == "reset" and "--hard" in args:
            self.asked.append(DISCARD)
        elif git == "clean" and has_flag(args, "f", "--force"):
            self.asked.append(DISCARD)

    def judge_gh(self, args):
        if args and args[0] in ("-R", "--repo"):
            args = args[2:]
        if args[:1] == ["api"]:
            options = read_options(args[1:], "XfFHpqt")
            method = options.get("X") or options.get("method")
            fields = {"f", "F", "field", "raw-field", "input"} & set(options) and "graphql" not in args
            changes = method.upper() != "GET" if method else fields  # 項目を付けると POST になる
        else:
            changes = args[:1] == ["repo"] and args[1:2] and args[1] in ("delete", "edit", "archive", "rename")
            changes = changes or args[:2] in (["gist", "create"], ["release", "create"], ["release", "edit"], ["release", "delete"])
        if changes:
            self.asked.append(GITHUB)


def decide(data):
    command = vault_guard.drop_heredocs(data["tool_input"]["command"].replace("\\\n", " "))
    command = re.sub(r'"?\$\(mktemp(?: -d)?\)"?', "/tmp/mktemp", command)
    command = re.sub(r"(?<=\s)\d(?=[<>])", "", command)  # 2>/dev/null の 2 を、消す対象と読まない
    inner = []
    while match := re.search(r"\$\(([^()]*)\)", command):  # $() の中は別のコマンドとして、あとで読む
        inner.append(match.group(1))
        command = command[: match.start()] + "$SUBSTITUTED" + command[match.end() :]
    judge = Judge(data.get("cwd") or "/")
    judge.variables["TMPDIR"] = tempfile.gettempdir()
    for part in [command] + inner:
        judge.run(part)
    return judge.asked


def main():
    try:
        reasons = decide(json.load(sys.stdin))
    except Exception as error:  # 素通しにすると、確認せずに実行されるため、判定できないときは止める
        print(f"[shell-guard] 判定できないため止めた: {type(error).__name__}", file=sys.stderr)
        sys.exit(2)
    if reasons:
        output = {
            "hookEventName": "PreToolUse",
            "permissionDecision": "ask",
            "permissionDecisionReason": "[shell-guard] " + " / ".join(dict.fromkeys(reasons)),
        }
        print(json.dumps({"hookSpecificOutput": output}, ensure_ascii=False))


if __name__ == "__main__":
    main()
