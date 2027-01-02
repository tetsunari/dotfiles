#!/usr/bin/env python3
"""PreToolUse(Edit|Write|Bash) hook: ~/vault の書き込みと外部送信を判定する(規約は rules/vault.md)

shared の変更と push は人に確認し、Bash での直接の書き換えは止める。agy と codex に Vault を渡す前に確認する。
コマンドを単語に分け、cd の移動先を追い、パスを実際の場所に直してから判定する。
スクリプトの中の書き込みと、本文を転記した依頼文は見つけられない。そこは規約で補う。
"""
import json
import os
import re
import shlex
import sys

HOME = os.path.realpath(os.path.expanduser("~"))
VAULT = os.path.realpath(os.path.join(HOME, "vault")).lower()  # macOS の標準のファイルシステムは大文字と小文字を区別しない
FOLDERS = ("inbox", "work", "personal", "shared")
# 規約の無い PC(WSL2 と Windows)では、新しい構造への記録を始めさせない
HAS_RULES = os.path.isfile(os.path.join(HOME, ".claude/rules/vault.md"))
GUARDED = ("shared",) if HAS_RULES else FOLDERS

OPERATORS = ";|&<>()`\n"
READERS = {"rg", "grep", "ls", "cat", "head", "tail", "wc", "echo", "printf", "cd", "test", "[", "[[", "stat", "du", "tree", "eza", "bat"}
READ_GIT = {"status", "log", "diff", "show", "fetch", "rev-parse", "rev-list", "ls-files"}
WRAPPERS = {"command", "env", "exec", "nohup", "time", "builtin"}
KEYWORDS = {"export", "if", "elif", "then", "else", "while", "until", "do", "done", "fi", "!", "{", "}"}
SHELLS = {"bash", "sh", "zsh", "eval"}
SENDERS = {"agy", "codex", "run_agy.py"}

NO_RULES = "この PC には rules/vault.md が無いので、Vault には保存しない"
KEEP_CHECKS = "push 前の検査を外す操作は止めている。フックと Git の設定はユーザーが直す"
WHOLE = "Vault 全体やフォルダごとの削除と移動は止めている。push していない記録と inbox は、GitHub に控えが無い"
EDIT_SHARED = "shared は GitHub を通してほかの PC にも届く。社外秘と私事が無いことを差分で確かめる"
PUSH_SHARED = "shared を GitHub に送る。送る差分に社外秘と私事が無いことを確かめる"
SEND = "Vault の中身は agy と codex に渡さない決まり。中身を渡さないことを確かめる"
USE_EDIT = (
    "shared を変える恐れのある Bash は止めている。読むときは Read か rg、変えるときは Edit か Write、"
    "git は git -C で実行する。文面にパスを書くときはファイルに書いて渡す"
)


def resolve(path, cwd):
    """実際の場所を小文字で返す"""
    if path == "~" or path.startswith("~/"):
        path = HOME + path[1:]
    return os.path.realpath(os.path.join(cwd, path)).lower()


def in_vault(path):
    return path == VAULT or path.startswith(VAULT + "/")


def folder(path):
    """Vault の直下のフォルダ名。Vault の外と、Vault そのものは空"""
    return path[len(VAULT) + 1 :].split("/")[0] if in_vault(path) else ""


def is_unknown(name):
    return bool(re.search(r"[$*?\[{]", name))  # 変数やワイルドカードは、どのフォルダか決まらない


def is_guarded(path):
    return folder(path) in GUARDED or is_unknown(folder(path))


def is_whole(path):
    """Vault そのものか、直下のフォルダそのもの"""
    path = re.sub(r"/\*$", "", path)
    return path == VAULT or (os.path.dirname(path) == VAULT and (folder(path) in FOLDERS or is_unknown(folder(path))))


def split_words(command):
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=OPERATORS)
        lexer.whitespace, lexer.whitespace_split, lexer.commenters = " \t\r", True, ""
        return list(lexer)
    except ValueError:  # 引用符が閉じていない
        return re.findall(r"[;|&<>()`\n]+|[^\s;|&<>()`]+", re.sub(r"[\"'\\]", "", command))


RUNS_BODY = r"(?<![\w.-])(bash|sh|zsh|python3?|node|perl|ruby)(?![\w./-])"
JOINED_SHARED = r"""["']/?vault(["']\s*[/,+]\s*["']/?|/)shared\b"""  # Path.home() / "vault" / "shared" など


def drop_heredocs(command, runs_body=RUNS_BODY):
    """ファイルに書くだけの本文と、agy と codex への依頼文は、コマンドとして読まない"""

    def replace(match):
        runs = re.search(runs_body, match.group(1))
        return match.group(0) if runs else match.group(1)

    return re.sub(r"(?ms)^([^\n]*<<-?[ \t]*([\"']?)(\w+)\2[^\n]*)\n.*?^[ \t]*\3[ \t]*$", replace, command)


def drop_comments(command):
    """コメントは実行されない。引用符の中の # は残す"""
    return re.sub(r"(?m)(\"(?:\\.|[^\"\\])*\"|'[^']*')|(?:^|(?<=\s))#[^\n]*", lambda m: m.group(1) or "", command)


def reads_git(words):
    """読むだけの git の操作か。words はサブコマンド以降の語"""
    git, args = (words[0], words[1:]) if words else ("", [])
    if git == "branch":
        return set(args) <= {"--show-current", "-a", "-r", "-v", "-vv"}
    return git in READ_GIT or (git == "remote" and (not args or args[0] in ("-v", "get-url")))


class Judge:
    def __init__(self, cwd):
        self.cwd = cwd
        self.variables = {"HOME": HOME}
        self.denied = []
        self.asked = []
        self.seen_guarded = False
        self.seen_xargs = False
        self.seen_vault = False
        self.seen_sender = False

    def run(self, command):
        words, writes, operator, outer = [], [], "", []
        for token in split_words(command) + [";"]:
            if token and not token.strip(OPERATORS):
                if not re.fullmatch(r"[<>]+[&|]?|&>>?", token):
                    self.segment(words, writes)
                    words, writes = [], []
                for bracket in token:  # 括弧を抜けると、cd の前の場所に戻る
                    if bracket == "(":
                        outer.append(self.cwd)
                    elif bracket == ")" and outer:
                        self.cwd = outer.pop()
                operator = token
                continue
            token = re.sub(r"\$\{?(\w+)\}?", lambda m: self.variables.get(m.group(1), m.group(0)), token)
            (writes if ">" in operator else words).append(token)
            operator = ""

    def paths(self, words, cwd):
        found = []
        for word in words:
            # --output=パス、変数=パス、-Cパス
            value = re.sub(r"^(--?[\w-]+=|\w+=|-[A-Za-z](?=[~/.]))", "", word)
            if not value.startswith("-"):
                found.append(resolve(value, cwd))
            # 文や式の中に書かれたパス
            found += [resolve(p, cwd) for p in re.findall(r"(?:~|%s)/[^\s\"'`;|&<>()]*" % re.escape(HOME), word)]
        return found

    def enter(self, words):
        """前置きの語と変数の代入を外し、cd の移動と、引用符の中のコマンドを追う"""
        while words and (words[0] in WRAPPERS | KEYWORDS or re.match(r"\w+=", words[0])):
            name, equal, value = words[0].partition("=")
            if equal:
                self.variables[name] = value
            words = words[1:]
        if words[:1] == ["for"]:  # 変数は、守る場所があればそれを、無ければ分からないままにする
            inside = [w for w in words[3:] if in_vault(resolve(w, self.cwd))]
            guarded = [w for w in words[3:] if set(w.lower().split("/")) & set(GUARDED)]
            if inside or guarded:
                self.variables[words[1]] = (guarded or inside)[-1]
            words = []
        name = os.path.basename(words[0]).lower() if words else ""
        for index, word in enumerate(words):
            if "$(" in word or "`" in word or (name in SHELLS and index and re.search(r"\s", word)):
                self.run(word)
        if name in ("cd", "pushd"):
            target = [w for w in words[1:] if not w.startswith("-")]
            self.cwd = os.path.join(self.cwd, os.path.expanduser(target[0]) if target else HOME)
            words = []
        return name, words

    def git_command(self, words):
        """git の共通オプションを外し、-C の移動先と、サブコマンド以降の語を返す"""
        cwd, rest = self.cwd, words[1:]
        while rest and rest[0].startswith("-"):
            takes_value = rest[0] in ("-C", "-c", "--git-dir", "--work-tree") and len(rest) > 1
            if rest[0] == "-C" and takes_value:
                cwd = os.path.join(cwd, os.path.expanduser(rest[1]))
            rest = rest[2:] if takes_value else rest[1:]
        return cwd, rest

    def segment(self, words, writes):
        name, words = self.enter(words)
        cwd, rest = self.git_command(words) if name == "git" else (self.cwd, [])
        git = rest[0] if rest else ""
        here = resolve(".", cwd)
        reads = name in READERS and not any(re.match(r"--(pre|output)(=|$)", w) for w in words)
        reads |= name == "gh" and words[1:2] in (["pr"], ["issue"]) and words[2:3] != ["checkout"]
        sends = not reads and not git and any(os.path.basename(w).lower() in SENDERS for w in words)
        self.seen_sender |= sends
        # 先頭の単語も、パスなら見る(Vault の中のスクリプトや、プログラムの本文に書かれたパス)
        arguments = self.paths(words if words and "/" in words[0] else words[1:], cwd)
        targets = self.paths(writes, self.cwd)
        every = arguments + targets + ([here] if words or writes else [])
        if not any(in_vault(p) for p in every):
            self.seen_xargs |= name == "xargs"
            if self.seen_xargs and self.seen_guarded:
                self.denied.append(USE_EDIT)
            return
        self.seen_vault = True

        text = " ".join(words).lower()
        touches_git = any(in_vault(p) and re.search(r"/\.git(/hooks|/config|$)", p) for p in arguments)
        skips_checks = "core.hookspath" in text or (git == "push" and "--no-verify" in words)
        if skips_checks or any("/.git/" in p for p in targets if in_vault(p)) or (touches_git and not reads and not git):
            self.denied.append(KEEP_CHECKS)

        operands = [w for w in words[1:] if not w.startswith("-")]
        removed = operands if name in ("rm", "rmdir") else operands[:-1] if name == "mv" else []
        if name == "find" and {"-delete", "-exec", "-execdir"} & set(words):
            removed = operands
        if any(is_whole(p) for p in self.paths(removed, cwd)):
            self.denied.append(WHOLE)

        guarded = is_guarded(here) or any(is_guarded(p) for p in arguments)
        self.seen_guarded |= guarded or VAULT in arguments + [here]
        self.seen_xargs |= name == "xargs"
        if any(is_guarded(p) for p in targets) or (self.seen_xargs and self.seen_guarded):
            self.denied.append(USE_EDIT if HAS_RULES else NO_RULES)
        elif guarded and words and not reads and not sends:
            self.judge_guarded(git, rest)

    def judge_guarded(self, git, words):
        if reads_git(words) and not any(re.match(r"--output(=|$)", w) for w in words):
            return
        if not HAS_RULES:
            self.denied.append(NO_RULES)
        elif git == "push":
            self.asked.append(PUSH_SHARED)
        elif not (git in ("add", "commit") or (git == "pull" and "--ff-only" in words)):
            self.denied.append(USE_EDIT)


def decide(data):
    tool, cwd = data["tool_name"], data.get("cwd") or "/"
    if tool == "Bash":
        command = data["tool_input"]["command"]
        if "vault" not in (command + cwd).lower():
            return None
        judge = Judge(cwd)
        text = drop_comments(drop_heredocs(command.replace("\\\n", " ")))
        judge.run(re.sub(r"\d?>&\d", "", text))  # 2>&1 の 1 を、ファイルと読まない
        if re.search(RUNS_BODY, command) and re.search(JOINED_SHARED, text):
            judge.denied.append(USE_EDIT if HAS_RULES else NO_RULES)
        if judge.denied:
            return "deny", judge.denied[0]
        names_vault = re.search(r"(~|\$HOME|\$\{HOME\}|%s)/vault\b(?!-)" % re.escape(HOME), command)
        if judge.seen_sender and (judge.seen_vault or names_vault):  # パイプと依頼文で渡す場合もあるので、全体で見る
            return "ask", SEND
        return ("ask", judge.asked[0]) if judge.asked else None
    if tool in ("Edit", "Write"):
        path = resolve(data["tool_input"]["file_path"], cwd)
        if in_vault(path) and "/.git/" in path:
            return "deny", KEEP_CHECKS
        if folder(path) in GUARDED:
            return ("ask", EDIT_SHARED) if HAS_RULES else ("deny", NO_RULES)
    return None


def main():
    try:
        decision = decide(json.load(sys.stdin))
    except Exception as error:  # 素通しにすると書き換えが通るため、判定できないときは止める
        print(f"[vault-guard] 判定できないため止めた: {type(error).__name__}", file=sys.stderr)
        sys.exit(2)
    if decision:
        output = {
            "hookEventName": "PreToolUse",
            "permissionDecision": decision[0],
            "permissionDecisionReason": "[vault-guard] " + decision[1],
        }
        print(json.dumps({"hookSpecificOutput": output}, ensure_ascii=False))


if __name__ == "__main__":
    main()
