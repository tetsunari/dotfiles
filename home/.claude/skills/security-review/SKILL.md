---
name: security-review
description: Use this skill when adding authentication, handling user input, working with secrets, creating API endpoints, or implementing payment/sensitive features. Provides comprehensive security checklist and patterns.
allowed-tools: Read, Grep, Write
---

# Security Review Skill

This skill ensures all code follows security best practices and identifies potential vulnerabilities.

See **`references/security-patterns.md`** for detailed code examples and implementation patterns.

## When to Activate

- Implementing authentication or authorization
- Handling user input or file uploads
- Creating new API endpoints
- Working with secrets or credentials
- Implementing payment features
- Storing or transmitting sensitive data
- Integrating third-party APIs

## 解析フェーズ

### Phase 1: リポジトリコンテキストの把握（先に実施）

コードを評価する前に、既存の安全なパターンを把握する：

1. 既存の認証・認可ミドルウェアの実装を確認する
2. 既存の入力バリデーション・サニタイズパターンを確認する
3. プロジェクトの認証モデルを把握する（ミドルウェア認証・リバースプロキシ・アプリ内認証など）

### Phase 2: 変更コードの比較分析

1. 新しいコードが既存のセキュリティパターンから逸脱していないか確認する
2. 新たな攻撃面（新しい API エンドポイント・外部入力受付箇所）を特定する
3. 既存の認可チェックをバイパスするコードが追加されていないか確認する

### Phase 3: 脆弱性アセスメント

以下のチェックリストを適用する。

## Security Checklist

### 1. Secrets Management
- [ ] No hardcoded API keys, tokens, or passwords
- [ ] All secrets in environment variables
- [ ] `.env.local` in .gitignore
- [ ] No secrets in git history
- [ ] Production secrets in hosting platform (Vercel, Railway)

### 2. Input Validation
- [ ] All user inputs validated with schemas (Zod recommended)
- [ ] File uploads restricted (size, type, extension)
- [ ] No direct use of user input in queries
- [ ] Whitelist validation (not blacklist)
- [ ] Error messages don't leak sensitive info

### 3. SQL Injection Prevention
- [ ] All database queries use parameterized queries
- [ ] No string concatenation in SQL
- [ ] ORM/query builder used correctly
- [ ] Supabase queries properly sanitized

### 4. Authentication & Authorization
- [ ] Tokens stored in httpOnly cookies (not localStorage)
- [ ] Authorization checks before sensitive operations
- [ ] Row Level Security enabled in Supabase
- [ ] Role-based access control implemented
- [ ] Session management secure

### 5. XSS Prevention
- [ ] User-provided HTML sanitized
- [ ] CSP headers configured
- [ ] No unvalidated dynamic content rendering
- [ ] React's built-in XSS protection used

### 6. CSRF Protection
- [ ] CSRF tokens on state-changing operations
- [ ] SameSite=Strict on all cookies
- [ ] Double-submit cookie pattern implemented

### 7. Rate Limiting
- [ ] Rate limiting on all API endpoints
- [ ] Stricter limits on expensive operations
- [ ] IP-based rate limiting
- [ ] User-based rate limiting (authenticated)

### 8. Sensitive Data Exposure
- [ ] No passwords, tokens, or secrets in logs
- [ ] Error messages generic for users
- [ ] Detailed errors only in server logs
- [ ] No stack traces exposed to users

### 9. Dependency Security
- [ ] Dependencies up to date
- [ ] No known vulnerabilities (npm audit clean)
- [ ] Lock files committed
- [ ] Dependabot enabled on GitHub
- [ ] Regular security updates

## Pre-Deployment Security Checklist

Before ANY production deployment:

- [ ] **Secrets**: No hardcoded secrets, all in env vars
- [ ] **Input Validation**: All user inputs validated
- [ ] **SQL Injection**: All queries parameterized
- [ ] **XSS**: User content sanitized
- [ ] **CSRF**: Protection enabled
- [ ] **Authentication**: Proper token handling
- [ ] **Authorization**: Role checks in place
- [ ] **Rate Limiting**: Enabled on all endpoints
- [ ] **HTTPS**: Enforced in production
- [ ] **Security Headers**: CSP, X-Frame-Options configured
- [ ] **Error Handling**: No sensitive data in errors
- [ ] **Logging**: No sensitive data logged
- [ ] **Dependencies**: Up to date, no vulnerabilities
- [ ] **Row Level Security**: Enabled in Supabase
- [ ] **CORS**: Properly configured
- [ ] **File Uploads**: Validated (size, type)
- [ ] **Wallet Signatures**: Verified (if blockchain)

### 10. AI固有リスク（OWASP LLM Top 10 2025）

- [ ] ユーザー入力をシステムプロンプトに直接連結していない（LLM01: プロンプトインジェクション）
- [ ] LLM出力をHTMLに埋め込む前にサニタイズしている（LLM02: インセキュアな出力処理）
- [ ] RAGデータ・外部ドキュメントからの機密情報漏洩チェック済み（LLM06: 機密情報漏洩）
- [ ] エージェントの権限が最小限に絞られている（LLM08: 過剰エージェント権限）
- [ ] ループ内でLLM APIを無制限呼び出ししていない（コスト暴走防止）
- [ ] `NEXT_PUBLIC_` プレフィックスにシークレットを格納していない

## 偽陽性フィルタリング基準

**信頼度 8/10 以上の発見のみ報告する。** 各発見について以下を確認：

1. 具体的な攻撃経路が存在するか（理論上ではなく実際に悪用可能か）
2. 実際のセキュリティリスクか（ベストプラクティスの欠如ではないか）
3. 具体的なコード箇所と攻撃シナリオを示せるか

### 報告しない項目（除外ルール）

上のチェックリストは実装時・デプロイ前の確認に使う。脆弱性として報告するかどうかは、この除外ルールを優先する。

- **DoS・リソース枯渇・レート制限の欠如** → 脆弱性としない
- **React / Angular 通常コンポーネントの XSS** → `dangerouslySetInnerHTML` 不使用の場合は除外
- **クライアントサイドの認証チェック欠如** → バックエンドが責任を持つ
- **環境変数・CLI フラグ経由の攻撃** → 信頼済み入力として扱う
- **パスのみ制御できる SSRF** → ホスト・プロトコルを制御できる場合のみ報告
- **UUID** → ランダムで推測不能と仮定
- **ログスプーフィング**
- **Markdown・ドキュメントファイル**

## 発見報告フォーマット

```markdown
## Vuln N: <脆弱性種別>: `<ファイルパス>:<行番号>`

* Severity: High / Medium（CVSS v3.1 基準）
* Confidence: <0.8〜1.0>
* Description: <具体的な問題の説明>
* Exploit Scenario: <攻撃者がどのように悪用するかの具体的シナリオ>
* Recommendation: <修正方法>
```

## レポート保存

レビュー実施時は結果を保存する：
- 保存先: `./security-reports/YYYY-MM-DD-security-review.md`
- `./security-reports/index.md` に1行追記する（ファイルがなければ作成）
- CI結果: High 以上の発見が 0 件なら `✅ pass`、1件以上なら `❌ fail`

## 深刻度判定基準（CVSS v3.1）

| 深刻度 | スコア | 対応期限 |
|--------|--------|---------|
| 🔴 致命的 | 9.0–10.0 | 即時修正 |
| 🟠 高 | 7.0–8.9 | 24時間以内 |
| 🟡 中 | 4.0–6.9 | 次PR時 |
| 🟢 低/問題なし | 0–3.9 | 任意 |

## コミット可否判定

| 状態 | 判定 |
|------|------|
| 🔴 致命的が1件以上 | 🚫 NG — 即時修正必須 |
| 🟠 高が3件以上 | 🚫 NG |
| 🟠 高が1〜2件 | ⚠️ 要修正後コミット |
| 🟡 中のみ | ✅ OK（修正推奨） |
| 問題なし | ✅ OK |

## AI生成コード特有の注意点

AIが修正・追加時に混入しやすいパターン：

- 既存認証パターンを無視した認証なしエンドポイント追加
- Secret Manager実装を無視したAPIキーベタ書き
- LLM出力の未エスケープHTML埋め込み
- 差分レビュー時の急速な脆弱性混入

## AI生成コード 動的リスク調査

使用技術スタックを対象に、コミュニティ報告ベースの既知リスクを調査してから手動レビューチェックリストを生成する。

### 実行手順

**Step 1: 技術スタック確認**
`package.json` / `pyproject.toml` 等からメイン技術スタックを特定する。

**Step 2: コミュニティ調査**
`web-researcher` エージェントに以下を委譲する：
```
「<技術スタック> AI生成コードによく見られるセキュリティ上の落とし穴・アーキテクチャ上の不整合・見落とされやすいロジックエラーを調べてください。
調査対象: X(Twitter)スレッド・Stack Overflow・GitHub Issues・技術ブログ
調査結果を高リスク領域のリストとして出力してください。」
```

**Step 3: 手動レビューチェックリスト生成**
調査結果に基づき、以下の観点で高リスク領域の手動チェックリストを生成する：

- **認証・認可**: プラットフォームチャネルの検証、権限昇格の見落とし
- **ディープリンク・ルーティング**: 未検証のパラメータ経由のリダイレクト
- **ログ・エラーハンドリング**: クラッシュレポートへの機密データのロギング
- **外部入力境界**: API レスポンス・Webhook・ファイルアップロードの未検証
- **状態管理**: 競合状態・TOCTOU・キャッシュポイズニング
- **依存関係**: AI が古いバージョンのAPIを使用していないか

### チェックリスト出力フォーマット

```markdown
## AI生成コード 手動レビューチェックリスト: <技術スタック>

### 高リスク領域
- [ ] <リスク領域>: <具体的に確認すべき箇所>
  - 根拠: <X/SO/GitHub等での報告>
  - 確認方法: <コードのどこを・どう見るか>

### 発見された既知パターン
<コミュニティ調査で判明したスタック固有の落とし穴>
```

## Resources

- [OWASP Top 10](https://owasp.org/www-project-top-ten/)
- [OWASP LLM Top 10 (2025)](https://owasp.org/www-project-top-10-for-large-language-model-applications/)
- [Next.js Security](https://nextjs.org/docs/security)
- [Supabase Security](https://supabase.com/docs/guides/auth)
- [Web Security Academy](https://portswigger.net/web-security)

---

**Remember**: Security is not optional. One vulnerability can compromise the entire platform. When in doubt, err on the side of caution.
