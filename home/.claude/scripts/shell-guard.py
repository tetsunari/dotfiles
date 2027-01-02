#!/usr/bin/env python3
"""PreToolUse(Bash) hook: 元に戻せない操作と外部への送信を、実行の前に人へ確認する

対象は、一時フォルダの外の再帰的な削除、Git の履歴や未コミットの変更を消す操作、GitHub の設定の変更、
curl と wget での送信。ルートとホームの削除は Claude Code 自身が止めるので、ここでは扱わない。
うっかりを防ぐための物で、スクリプトの中の操作と、ここに無い道具(scp、各言語の HTTP など)は見つけられない。
cd は成功する前提で、移動先を決める。
確認を出すと、コマンド全体が auto モードの判定を通らない。ほかの操作と混ざっているときは、止めて分けさせる。
コマンドの読み取りは vault-guard.py の物を使う。
"""
import importlib.util
import json
import os
import re
import sys
import tempfile
from itertools import dropwhile, takewhile
from urllib.parse import urlsplit

spec = importlib.util.spec_from_file_location("vault_guard", os.path.join(os.path.dirname(os.path.realpath(__file__)), "vault-guard.py"))
vault_guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vault_guard)

TEMP = {os.path.realpath(p).lower() for p in ("/tmp", "/var/tmp", tempfile.gettempdir())}
GITHUB_CHANGES = {
    *("repo delete", "repo edit", "repo archive", "repo rename", "repo deploy-key add", "repo deploy-key delete"),
    *("gist create", "release create", "release edit", "release delete", "release upload"),
    *("secret set", "secret delete", "variable set", "variable delete", "workflow run"),
}
CURL_VALUES = "AbcCdDeEFhHKmoPQrtTuUwxXyYz"  # 値を取る短いオプション
CURL_SWITCHES = {"silent", "show-error", "fail", "location", "include", "insecure", "compressed", "verbose", "get"}
REBUILT = {"node_modules", "dist", "coverage", ".next", ".turbo", "__pycache__", ".pytest_cache", ".mypy_cache"}
# 確認の要る操作と同じコマンドにあってもよい物。読み取りと、場所の準備だけ
QUIET = vault_guard.READERS | {"", "pushd", "popd", "pwd", "true", "sleep", "date", "basename", "dirname", "mktemp", "mkdir", "touch", "exit"}
RUNS_BODY = r"(?:^|[;|&(])\s*(?:\S*/)?(?:bash|sh|zsh)\b"
LOCAL = {"localhost", "127.0.0.1", "::1", "0.0.0.0"}

REMOVE = "一時フォルダの外をまとめて消す。ゴミ箱に入らず、元に戻せない。消す場所と、要る物が無いことを確かめる"
REWRITE = "GitHub の履歴かブランチを、上書きするか消す。ほかの PC や人の変更が消えないことを確かめる"
DISCARD = "コミットしていない変更を捨てる。元に戻せない。残したい変更が無いことを確かめる"
GITHUB = "GitHub の設定を変えるか、内容を公開する。対象と、公開の範囲を確かめる"
SEND = "データを外部に送る。送る先と、送る内容に秘密や個人情報が無いことを確かめる"
WHOLE_COMMAND = "Yes と答えると、auto モードの判定を通らずに実行される"
SPLIT = (
    "人の確認が要る操作が、ほかの操作と同じコマンドに入っている。確認が要る操作だけを1つのコマンドで実行し、"
    "ほかの操作は別のコマンドに分ける。確認が要る理由："
)


def in_temp(path):
    """一時フォルダの中の、決まった場所。一時フォルダそのものと、その直下の一括指定は含めない"""
    return any(re.match(r"[^/*?]+(/|$)", path[len(t) + 1 :]) for t in TEMP if path.startswith(t + "/"))


def has_flag(words, short, *long):
    """-rf のようにまとめた短いオプションか、長いオプションがあるか"""
    return any(re.match(r"-[A-Za-z]*[%s]" % short, w) or w.split("=")[0] in long for w in words)


def read_options(words, takes_value):
    """オプションと値の組。-sXPOST は s と X=POST に分ける。takes_value は、値を取る短いオプションの文字"""
    found = []
    for word, following in zip(words, words[1:] + [""]):
        if word.startswith("--"):
            name, equal, value = word[2:].partition("=")
            found.append((name, value if equal else following))
        elif word.startswith("-"):
            for index, letter in enumerate(word[1:], 2):
                found.append((letter, word[index:] or following))
                if letter in takes_value:
                    break
    return found


def sends_data(name, words):
    pairs = read_options(words, CURL_VALUES if name == "curl" else "OoPeTtwQUaiADIRX")
    options = dict(pairs)
    method = options.get("X" if name == "curl" else "method") or options.get("request", "GET")
    if method.upper() not in ("GET", "HEAD"):
        return True
    if name == "wget":
        return any(re.match(r"(post|body)-(data|file)$", o) for o in options)
    if "G" in options or "get" in options:  # 検索の条件を URL に付けて読み取る。ファイルの中身を付けるときは送信
        return any(re.match(r"d$|data", o) and re.match(r"[^=]*@", value) for o, value in pairs)
    return any(re.match(r"[dFT]$|data|json$|form|upload-file$", o) for o in options)


def is_local(words):
    """宛先がすべて、この PC の中か"""
    urls = []
    for previous, word in zip([""] + words, words):
        if previous.startswith("--"):  # 知らないオプションの次でも、URL なら宛先として見る
            is_value = not re.search(r"=|^--url$", previous) and previous[2:] not in CURL_SWITCHES and "://" not in word
        else:
            is_value = re.match(r"-[^%s]*[%s]$" % (CURL_VALUES, CURL_VALUES), previous)
        word = word.removeprefix("--url=")
        if not word.startswith("-") and not is_value:
            urls.append(word)
    hosts = [urlsplit(u if "://" in u else "http://" + u).hostname for u in urls]
    return bool(hosts) and all(h in LOCAL for h in hosts)


def names_path(args, cwd):
    """git checkout の引数に、ブランチではなくファイルがあるか"""
    operands = [a for a in args if not a.startswith("-")]
    if {"--", "."} & set(args):
        return True
    if has_flag(args, "bBt", "--orphan", "--track"):
        return False
    return len(operands) > 1 or any(re.search(r"[*?\[]", a) or os.path.exists(os.path.join(cwd, a)) for a in operands)


def discards(git, args, cwd):
    """コミットしていない変更を捨てる git の操作か"""
    if git == "restore":
        return not has_flag(args, "S", "--staged") or has_flag(args, "W", "--worktree")
    return (
        (git == "reset" and "--hard" in args)
        or (git == "clean" and has_flag(args, "f", "--force"))
        or (git == "rm" and has_flag(args, "f", "--force") and "--cached" not in args)
        or (git == "checkout" and (has_flag(args, "f", "--force") or names_path(args, cwd)))
        or (git == "switch" and has_flag(args, "f", "--force", "--discard-changes"))
        or (git == "stash" and args[:1] in (["drop"], ["clear"]))
    )


def is_temp(path, cwd):
    """移動先や変数の中身が分からない場所は、一時フォルダと読まない"""
    full = path if path.startswith(("/", "~")) else os.path.join(cwd, path)
    return not re.search(r"[$`]", full) and in_temp(vault_guard.resolve(full, "/"))


class Judge(vault_guard.Judge):
    depth = 0

    def __init__(self, cwd, pick=0):
        super().__init__(cwd, pick)
        self.variables["TMPDIR"] = tempfile.gettempdir()
        self.active = set()  # 読み取り以外の操作
        self.others = set()  # そのうち、確認の要らない物

    def run(self, command):
        """引用符や $() の中は別のシェルなので、中での移動と変数を外に持ち越さない"""
        before = self.cwd, dict(self.variables)
        self.depth += 1
        super().run(command)
        self.depth -= 1
        if self.depth:
            self.cwd, self.variables = before

    def segment(self, words, writes):
        found = len(self.asked)
        if words and words[0] in ("timeout", "nice"):
            words = list(dropwhile(lambda w: re.match(r"-|[\d.]+[smhd]?$", w), words[1:]))
        stays = any(re.match(r"[-+]", w) for w in words[1:])
        name, words = self.enter(words)
        if name == "popd" or (name == "pushd" and stays):
            self.cwd = "$UNKNOWN"
        self.judge(name, words)
        quiet = name in QUIET or (name == "git" and vault_guard.reads_git(self.git_command(words)[1]))
        # bash -c の中身は、別に数えてある
        quiet |= name == "eval" or (name in vault_guard.SHELLS and any(re.match(r"-\w*c$", w) for w in words[1:]))
        side_effect = any(re.match(r"--(pre|output)(=|$)", w) for w in words)
        side_effect |= not all(w.isdigit() or w == "/dev/null" or is_temp(w, self.cwd) for w in writes)
        if not quiet or side_effect or len(self.asked) > found:
            self.active.add((self.cwd, *words))
            if len(self.asked) == found:
                self.others.add((self.cwd, *words))

    def judge(self, name, words):
        args = words[1:]
        if name == "xargs":
            if has_flag(list(dropwhile(lambda w: os.path.basename(w) != "rm", args)), "rR", "--recursive"):
                self.asked.append(REMOVE)
        elif name == "rm" and has_flag(args, "rR", "--recursive"):
            self.judge_removal([w for w in args if not w.startswith("-")])
        elif name == "find" and ("-delete" in args or ({"-exec", "-execdir"} & set(args) and "rm" in args)):
            self.judge_removal(list(takewhile(lambda w: not w.startswith("-"), args)) or ["."])
        elif name == "git":
            self.judge_git(*self.git_command(words))
        elif name == "gh":
            self.judge_gh(args)
        elif name in ("curl", "wget") and sends_data(name, args) and not is_local(args):
            self.asked.append(SEND)

    def judge_removal(self, targets):
        if not all(REBUILT & set(os.path.normpath(t).split("/")) or is_temp(t, self.cwd) for t in targets):
            self.asked.append(REMOVE)

    def judge_git(self, cwd, words):
        git, args = (words[0], words[1:]) if words else ("", [])
        if has_flag(args, "n", "--dry-run") and git in ("push", "clean"):
            return
        if git == "push":
            forced = has_flag(args, "fd", "--force", "--force-with-lease", "--delete", "--mirror", "--prune")
            if forced or any(re.match(r"[+:]", a) for a in args):
                self.asked.append(REWRITE)
        elif git == "worktree" and args[:1] == ["remove"] and has_flag(args, "f", "--force"):
            if not all(is_temp(a, cwd) for a in args[1:] if not a.startswith("-")):
                self.asked.append(DISCARD)
        elif discards(git, args, cwd) and (git == "stash" or not is_temp(".", cwd)):  # stash は worktree の間で共有される
            self.asked.append(DISCARD)

    def judge_gh(self, args):
        if args and args[0] in ("-R", "--repo"):
            args = args[2:]
        if "--help" in args:
            return
        if args[:1] == ["api"]:
            options = dict(read_options(args[1:], "XfFHpqt"))
            method = options.get("X") or options.get("method")
            fields = {"f", "F", "field", "raw-field", "input"} & set(options)
            changes = method.upper() != "GET" if method else fields  # 項目を付けると POST になる
            if "graphql" in args:
                changes = "input" in options or any(re.search(r"\bmutation\b|(^|=)query=(@|\$SUBSTITUTED)", a) for a in args)
        else:
            action = " ".join(args[:2])
            args = [a.removesuffix("=true") for a in args]
            changes = {action, " ".join(args[:3])} & GITHUB_CHANGES or (action == "repo create" and "--public" in args)
            changes = changes or (action == "repo sync" and "--force" in args)
        if changes:
            self.asked.append(GITHUB)


def decide(data):
    command = vault_guard.drop_heredocs(data["tool_input"]["command"].replace("\\\n", " "), RUNS_BODY)
    command = vault_guard.drop_comments(command)
    # 一重引用符の中の $() と ` は実行されない
    command = re.sub(r"(\"(?:\\.|[^\"\\])*\")|'[^']*'", lambda m: m.group(1) or re.sub(r"`|\$\(", "", m.group(0)), command)
    command = re.sub(r'"?\$\(mktemp(?: -d| -t [\w.-]+| /tmp/[\w.-]+)*\)"?', "/tmp/mktemp", command).replace("${TMPDIR:-/tmp}", "/tmp")
    command = re.sub(r"(?<=\s)\d(?=[<>])", "", command)  # 2>/dev/null の 2 を、消す対象と読まない
    inner = []
    while match := re.search(r"\$\(([^()]*)\)", command):  # $() の中は別のコマンドとして、あとで読む
        inner.append(match.group(1))
        command = command[: match.start()] + "$SUBSTITUTED" + command[match.end() :]
    command = re.sub(r"\\[()]", " ", command)  # find の条件をまとめる括弧は、コマンドの区切りではない

    def run(judge):
        judge.run(command)
        judge.depth = 1
        for part in inner:
            judge.run(part)

    judges = vault_guard.judge_all(Judge, data.get("cwd") or "/", run)
    reasons = list(dict.fromkeys(reason for judge in judges for reason in judge.asked))
    # vault-guard.py が確認を出すコマンドも、読み取り以外の操作が2つ以上あれば分けさせる
    vault = vault_guard.decide(data)
    if vault and vault[0] == "ask" and len(set().union(*(judge.active for judge in judges))) > 1:
        return "deny", SPLIT + " / ".join([vault[1], *reasons])
    if not reasons:
        return None
    if any(judge.others for judge in judges if judge.asked) or len(reasons) > 1:
        return "deny", SPLIT + " / ".join(reasons)
    return "ask", f"{reasons[0]}。{WHOLE_COMMAND}"


def main():
    try:
        decision = decide(json.load(sys.stdin))
    except Exception as error:  # 素通しにすると、確認せずに実行されるため、判定できないときは止める
        print(f"[shell-guard] 判定できないため止めた: {type(error).__name__}", file=sys.stderr)
        sys.exit(2)
    if decision:
        output = {
            "hookEventName": "PreToolUse",
            "permissionDecision": decision[0],
            "permissionDecisionReason": "[shell-guard] " + decision[1],
        }
        print(json.dumps({"hookSpecificOutput": output}, ensure_ascii=False))


if __name__ == "__main__":
    main()
