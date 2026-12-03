# ProcessCommandRunnerTests の時間上限の見直し

## 目的

GitHub Actions の `macos-26` ランナーでは、テストプロセス全体が数秒止まることがある。run 47162225293 では、子プロセスを起動しないメモリ内のテストまで 3.9〜4.2 秒かかり、`ProcessCommandRunnerTests` の時間上限（3 秒と 5 秒）を超えた 4 件が失敗した。11/20 の run 44687813430 でも同じ 4 件が失敗している。コードに不具合はなく、上限に余裕が足りないことが原因である。

## ゴール

- ランナーが数秒止まっても、`ProcessCommandRunner` が正しく動いていればテストが通る。
- タイムアウト、SIGKILL、キャンセルが効かない場合は、これまでどおりテストが失敗する。

## 非ゴール

- `ProcessCommandRunner` 本体の変更。
- ランナーが止まる原因の特定。
- SIGKILL が効かず子プロセスが終わらない場合に、テストが永久に待つ問題の解消。

## アプローチ

- A（採用）: 上限を、正常時と壊れたときの所要時間を区別できる範囲で緩める。正常時の実行時間は変わらず、停止に対する余裕だけが増える。
- B: 同じテスト内で基準時間を測って差し引く。停止はテストの途中で起きるため、基準時間に入るとは限らない。
- C: スイートを `.serialized` にする。メモリ内だけのテストも止まっていたため、テスト同士の取り合いは原因ではなく、効果が薄い。

## 設計

- 時間を測るテストの子プロセスは `sleep 30` にそろえ、壊れたときの所要時間を 30 秒以上にする。`timeoutThrowsTimedOut` の `exec sleep 5` は `exec sleep 30` に変える。`killsChildThatIgnoresTerminate` は TERM を無視して終わらないループのままにする。
- 上限は 15 秒に統一する。正常時の所要時間（タイムアウト 0.5 秒、SIGKILL までの猶予 2 秒）に今回の停止約 4 秒が 3 倍まで重なっても収まり、壊れたときの 30 秒とは区別できる。
- 対象は `timeoutThrowsTimedOut`、`killsChildThatIgnoresTerminate`、`grandchildHoldingPipeDoesNotBlockTimeout`、`backgroundChildHoldingPipeAfterExitTimesOut`、`cancellationTerminatesChild` の 5 件。
- 上限の値は、意味を書いたコメントとともに定数 1 つにまとめる。
