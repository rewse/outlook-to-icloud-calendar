# ProcessCommandRunnerTests の時間上限の見直し 実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** CI ランナーが数秒止まっても `ProcessCommandRunnerTests` が誤って失敗しないようにし、タイムアウト、SIGKILL、キャンセルが効かないときは引き続き失敗させる。

**Architecture:** テストだけを変更する。時間上限を 15 秒の定数 1 つにまとめ、時間を測るテストの子プロセスを `sleep 30` にそろえて、壊れたときの所要時間が上限を必ず超えるようにする。

**Tech Stack:** Swift Testing、`make test`

**Spec:** `docs/superpowers/archive/specs/2026-12-04-process-runner-test-bounds-design.md`

## Global Constraints

- `Sources/` は変更しない。
- 上限は 15 秒。壊れたときの子プロセスの所要時間は 30 秒以上。
- テスト出力に警告を出さない。
- コミット前に `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files` を通す。

## Review Focus

- タイムアウトが効かない実装: `sleep 30` が最後まで走り、`Issue.record("expected a throw")` で失敗すること。Task 1 Step 3 で確かめる。
- SIGKILL が送られない実装: `killsChildThatIgnoresTerminate` は終わらずに待ち続ける。仕様の非ゴールなので、テストは追加しない。

---

### Task 1: 時間上限を 15 秒の定数にまとめる

**Files:**
- Modify: `Tests/Outlook2iCloudCalCoreTests/MCPorterSourceTests.swift`（`struct ProcessCommandRunnerTests` 内）

**Interfaces:**
- Consumes: なし
- Produces: `ProcessCommandRunnerTests` の `private static let maxElapsed: Duration`

- [ ] **Step 1: 定数を追加して 5 件のテストを書き換える**

`private let shell` の下に次の定数を置く。

```swift
    /// Upper bound for runs that must end early. It leaves room for CI runners that stall the
    /// whole test process for several seconds, and stays well below the 30 seconds a child
    /// takes when the timeout, kill, or cancellation does not work.
    private static let maxElapsed = Duration.seconds(15)
```

各テストの変更は次のとおり。

| テスト | スクリプト | 上限 |
|---|---|---|
| `timeoutThrowsTimedOut` | `"exec sleep 5"` → `"exec sleep 30"` | `.seconds(3)` → `Self.maxElapsed` |
| `killsChildThatIgnoresTerminate` | 変更なし | `.seconds(5)` → `Self.maxElapsed` |
| `grandchildHoldingPipeDoesNotBlockTimeout` | 変更なし | `.seconds(3)` → `Self.maxElapsed` |
| `backgroundChildHoldingPipeAfterExitTimesOut` | 変更なし | `.seconds(3)` → `Self.maxElapsed` |
| `cancellationTerminatesChild` | 変更なし | `.seconds(3)` → `Self.maxElapsed` |

- [ ] **Step 2: テストが通ることを確かめる**

Run: `make test FILTER="ProcessCommandRunnerTests"`
Expected: `ProcessCommandRunnerTests` の 7 件が警告なしで pass する。

- [ ] **Step 3: タイムアウトが効かないと失敗することを確かめる**

`Sources/Outlook2iCloudCalCore/CommandRunner.swift` の `wait(for:timeout:)` で `try await Task.sleep(for: timeout)` を一時的に `try await Task.sleep(for: .seconds(60))` に変えて実行する。

Run: `make test FILTER="timeoutThrowsTimedOut|grandchildHoldingPipeDoesNotBlockTimeout"`
Expected: 子プロセスが約 30 秒で自然に終わるため、2 件とも `expected a throw` で fail する。

確認後に一時的な変更を戻し、`git -P diff --stat Sources` が空であることを確かめる。

- [ ] **Step 4: 全テストと pre-commit を通す**

Run: `make test`
Expected: 88 件が警告なしで pass する。

Run: `git add docs/superpowers Tests && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files`
Expected: すべての hook が Passed。

- [ ] **Step 5: Commit**

```bash
git add Tests/Outlook2iCloudCalCoreTests/MCPorterSourceTests.swift docs/superpowers
git commit -m "test: loosen ProcessCommandRunner time bounds for stalling CI runners"
```

マージ時に spec と plan を `docs/superpowers/archive/` へ移す。
