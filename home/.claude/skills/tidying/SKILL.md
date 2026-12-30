---
name: tidying
description: 振る舞いを変えずにコードの構造だけを小さく整える時に使う（Kent Beck の Tidy First）。「整理して」「リファクタして」「コードが汚い」「tidy up this code」と言われた時、機能変更の前に読みにくいコードを見つけた時、機能の完成後に起動。メソッドの抽出・変数名の変更・重複の除去を、機能変更とは別のコミットで行う。効率の改善が目的なら simplify を使う。
allowed-tools: Read, Edit
---

# INSTRUCTIONS

Apply Kent Beck's "Tidy First?" philosophy: small, safe structural changes that improve code without changing behavior. Tidying is separate from feature work and gets its own commits.

- **Behavior Contract**: See `references/behavior-contract.md` for what defines "behavior" (inputs, outputs, side effects, errors)
- **Context Boundaries**: See `references/context-boundaries.md` for frontend/backend/CLI/library specifics

## Core Principle

> "Tidying is a special kind of refactoring... tidying is small, and you never need to tidy."

Tidyings are:
- **Small**: Minutes, not hours
- **Safe**: Structure only, no behavior change
- **Optional**: You choose when (or if) to tidy
- **Separate**: Own commits, distinct from behavioral changes

## The Three Timings

| Timing | Trigger | Flow |
|--------|---------|------|
| **Tidy First** | Code is hard to change | tidy → `refactor:` commit → behavioral change → `feat:/fix:` commit |
| **Tidy After** | Feature revealed better structure | behavioral change → `feat:/fix:` commit → tidy → `refactor:` commit |
| **Tidy Later** | Tidying too big or off-focus | Note opportunity → backlog/TODO → continue current work |

## Decision Framework

```
1. Does this code need to change for my current task?
   No  → Tidy Later (or never)
   Yes ↓
2. Would tidying make my change easier/safer?
   No  → Make behavioral change, consider Tidy After
   Yes ↓
3. Is the tidying small (< 15 minutes)?
   No  → Tidy Later, make behavioral change anyway
   Yes → Tidy First, then make behavioral change
```

## When NOT to DRY

> "Duplication is far cheaper than the wrong abstraction." — Sandi Metz

Keep code inline when:
- Pattern is simple and self-explanatory (`vec![]`, `None`, error returns)
- Abstraction adds indirection without clarity
- Repetitions might evolve differently
- grep/search is easier with inline code

## Reference

Based on: *Tidy First?* by Kent Beck (2023)
