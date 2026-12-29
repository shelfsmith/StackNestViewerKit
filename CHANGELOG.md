# 変更履歴 / Changelog

注目すべき変更をすべてここに記録する。書式は [Keep a Changelog](https://keepachangelog.com/ja/1.1.0/)、版は
[Semantic Versioning](https://semver.org/lang/ja/) に従う。各項目は日本語と英語で書く（GitHub Release の本文になる）。

All notable changes are recorded here, following [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](https://semver.org/). Each entry is written in Japanese and English; it becomes the GitHub
Release notes.

## [Unreleased]

## [0.4.0] - 2026-12-29

### 追加 / Added

- 本の開き直し。ビューアの履歴などから、StackNest が前に渡した本を、参照ファイルの期限が切れた後でも開き直せる。`StackNestReopener.reopen(_:)` に保存しておいた券を渡すと、StackNest が新しい参照ファイルで本を渡し直す（本はいつもの「開く」として届く）。StackNest が動いていなければ起動し、つながるまで待って送り直す。結果は `StackNestReopenOutcome`（`handedOver`・`preparing`）、失敗は英日の文言を持つ `StackNestReopenError`。対応した版の StackNest で、外部ビューアからの開き直しを許可したときに使える。ビューアの履歴からの開き直しは qoo-oji さんの発案。
  Reopening books. A viewer can reopen a book StackNest handed over earlier, from its history for example, even after the reference file has expired. Pass a saved ticket to `StackNestReopener.reopen(_:)` and StackNest hands the book over again with a new reference file (it arrives as an ordinary open). If StackNest isn't running, the kit launches it, then waits and resends until it can connect. The result is a `StackNestReopenOutcome` (`handedOver` or `preparing`), and failures are a `StackNestReopenError` with English and Japanese messages. It needs a version of StackNest that supports reopening, with reopening allowed for external viewers. Reopening from a viewer's history was qoo-oji's idea.
- `StackNestBookReference.reopenTicket` と `StackNestReopenTicket`。参照ファイルの任意の項目 `reopenTicket` を読む。券は `Codable` で、本の記録と一緒に保存できる（秘密なので、`description`・`dump` では伏せる。保存の形は版をまたいで読める）。券が無い・形が外れる・`book` が `http` の `127.0.0.1` でポートを明示した URL でないときは nil（参照ファイルは断らない）。作る側は `with(reopenTicketToken:)` で付ける。`StackNestBookReference` の `==`・`hash(into:)` は券も比べる。券の無い参照ファイルのバイト列は前と同じ。
  `StackNestBookReference.reopenTicket` and `StackNestReopenTicket`, which read the optional `reopenTicket` key of a reference file. The ticket is `Codable` and can be saved with the viewer's record of the book (it is a secret, so `description` and `dump` redact it; the saved form stays readable across versions). nil when absent or malformed, or when `book` isn't an `http` URL on `127.0.0.1` with an explicit port (the file is still accepted). Producers attach it with `with(reopenTicketToken:)`. `StackNestBookReference`'s `==` and `hash(into:)` include the ticket. Files without a ticket encode to the same bytes as before.
- `StackNestReopenError.retryAfter`。頼みすぎで断られたとき（`tooManyRequests`）に、もう一度頼むまで待つ時間。
  `StackNestReopenError.retryAfter`, how long to wait before asking again after `tooManyRequests`.
- `StackNestLauncher`。`StackNestReopener` が StackNest を起動する処理で、`StackNestReopener.Configuration.launcher` で差し替えられる。`application(at:)` は決めた場所の StackNest を起動する（開発中の版を試すときなど）。
  `StackNestLauncher`, the step `StackNestReopener` uses to launch StackNest, replaceable through `StackNestReopener.Configuration.launcher`. `application(at:)` launches the StackNest at a given location (to try a development build, for example).
- 見立ての `StackNestStubServer` が開き直しの頼みに答える（`reopenConfiguration()`・`reopenTicketToken`・`onReopen(_:)`・`reopenRequests`）。実物の StackNest を起動せずに試せる。
  The stub `StackNestStubServer` answers reopen requests (`reopenConfiguration()`, `reopenTicketToken`, `onReopen(_:)` and `reopenRequests`), so they can be tested without launching the real StackNest.
- 形式の文書に `reopenTicket` と `POST /api/v1/viewer/reopen` を、DocC に手引き「本の開き直し」を足した。
  Added `reopenTicket` and `POST /api/v1/viewer/reopen` to the format document, and the guide "Reopening Books" to the DocC documentation.

### 変更 / Changed

- `StackNestViewerKit` が AppKit を使うようになった（StackNest が動いているかの確かめと起動のため）。依存パッケージは増えない。`StackNestViewerKitCore` はこれまでどおり AppKit を使わない。
  `StackNestViewerKit` now uses AppKit, to check whether StackNest is running and to launch it. No package dependencies were added. `StackNestViewerKitCore` still doesn't use AppKit.

### 修正 / Fixed

- `makeURLSessionConfiguration` で渡された設定の `proxyConfigurations` も外すようにした（これまでは `connectionProxyDictionary` だけを空にしていた）。
  Proxies in the `proxyConfigurations` of a configuration supplied through `makeURLSessionConfiguration` are now removed too (previously only `connectionProxyDictionary` was cleared).

## [0.3.0] - 2026-12-02

### 追加 / Added

- `StackNestBookManifest.bookIdentity`。StackNest が manifest に付ける本の同一性（同じライブラリの同じ本なら、改題・移動・StackNest の再起動・リモートの本の中継を通しても同じ値）。ビューアが本ごとの記録の鍵に使える。付かない・形が外れるときは nil（manifest は断らない）。形の検査は `StackNestBookManifest.isAcceptableBookIdentity(_:)` と上限の長さ `StackNestBookManifest.maxBookIdentityLength`（128）で公開する。見立ての `StackNestStubServer.setBookIdentity(_:)` で試せる。`StackNestBookManifest` の `==` は同一性も比べる。
  `StackNestBookManifest.bookIdentity`, the book identity StackNest adds to the manifest (the same value for the same book of the same library across renames, moves, StackNest restarts and the relay for remote books), which viewers can use as the key for what they keep per book. nil when absent or malformed (the manifest is still accepted). The shape check is public as `StackNestBookManifest.isAcceptableBookIdentity(_:)`, with the length limit `StackNestBookManifest.maxBookIdentityLength` (128). Try it with the stub's `StackNestStubServer.setBookIdentity(_:)`. `StackNestBookManifest`'s `==` includes the identity.
- `StackNestBookSession.Configuration.requestsPageNames`（既定 false）と `StackNestBookManifest.pageNames`。ON にすると manifest の要求に `?pageNames=1` を付け、StackNest が返すページの名前（書庫の中のパス・フォルダの本のファイル名。StackNest のページ番号の順）を読む。名前を返さない古い StackNest でも manifest はそのまま読める。数がページ数と違う・空・重複（正準等価）・表示を崩す文字（制御文字・U+2028/U+2029・双方向の書式指定）・長すぎる名前（`StackNestBookManifest.maxPageNameBytes` = UTF-8 で 1024 バイトを超える）を含む一覧は、まるごと nil にする。見立ての `StackNestStubServer.setPageNames(_:)` で試せる。`StackNestBookManifest` の `==` は名前も比べる。
  `StackNestBookSession.Configuration.requestsPageNames` (off by default) and `StackNestBookManifest.pageNames`. When on, manifest requests add `?pageNames=1` and read the page names StackNest returns (paths inside the archive, file names for folder books, in StackNest page order). Older StackNest versions that don't return names still give a normal manifest. A list whose count differs from the page count, or with an empty, repeated (canonically equivalent), overlong name (over `StackNestBookManifest.maxPageNameBytes`, 1024 UTF-8 bytes) or one with characters that break the display (control characters, U+2028/U+2029, bidirectional formatting), becomes nil as a whole. Try it with the stub's `StackNestStubServer.setPageNames(_:)`. `StackNestBookManifest`'s `==` includes the names.
- `StackNestBookManifest.init(pageCount:direction:format:etag:bookIdentity:pageNames:)`。`bookIdentity` と `pageNames` を値から渡して manifest を作る（どちらも省略でき、省略すると nil。片方だけ・両方を渡せる）。`init(pageCount:direction:format:etag:)` もこれまでどおり使える。
  `StackNestBookManifest.init(pageCount:direction:format:etag:bookIdentity:pageNames:)`, which builds a manifest with `bookIdentity` and `pageNames` from values (each can be left out and is then nil, so either or both can be given). `init(pageCount:direction:format:etag:)` still works as before.
- `StackNestHandoffGroup` と `StackNestBookReference.handoff`。StackNest で複数の本をいっしょに渡したとき、参照ファイルに入る組の印（同じ組で共通の `id`・選んだ並びの `index`・冊数 `count`）を読み書きする。作る側の `StackNestHandoffGroup.init(id:index:count:)` は読む側が捨てる値（印は 8〜64 文字の英数字と `-`・`_`、`0 ≤ index < count ≤ StackNestHandoffGroup.maxCount` = 10,000）を投げる。組は参照ファイルの `init(…handoff:)` と `with(handoff:)`（組の冊数が後で決まる作る側のために、組だけを差し替える）で付ける。読む側は形の外れた組を nil にする（参照ファイルは断らない）。組の無い参照ファイルのバイト列は前と同じ。サンプル `reference-v1-handoff.stacknestbook` を足した。`StackNestBookReference` の `==`・`hash(into:)` は組も比べる（組の無い 2 つの値は前と同じに比べる）。
  `StackNestHandoffGroup` and `StackNestBookReference.handoff`, which read and write the group mark a reference file carries when StackNest hands several books over together (an `id` shared by the group, the selection-order `index` and the group size `count`). The producer's `StackNestHandoffGroup.init(id:index:count:)` throws for values a reader would drop (an identifier of 8 to 64 ASCII letters, digits, `-` and `_`, and `0 ≤ index < count ≤ StackNestHandoffGroup.maxCount`, 10,000). The group is attached with the reference's `init(…handoff:)` and `with(handoff:)` (which replaces only the group, for producers that learn the group's size later). Readers turn a malformed group into nil (the file is still accepted). Files without a group encode to the same bytes as before. Added the sample `reference-v1-handoff.stacknestbook`. `StackNestBookReference`'s `==` and `hash(into:)` include the group (two values without one compare as before).

### 修正 / Fixed

- 書き戻しの役で、送信の最中に止まった新しいページが、送信の失敗の後に送られないまま残ることがあった（まとめ待ちが送信の終わりより先に発火して空振りし、次の `note`・`flush`・`close` まで送られなかった。時間切れの失敗はまとめ待ちより長いので、この順がふつう）。失敗の後にまとめ待ちを張り直す（最初に止まった時刻から数えるので、`maxWait` を過ぎていればすぐ送る）。失敗したページそのものしか残っていないとき、送信の最中に `flush()` を受けたときに止まっていたページ（`flush` は成功した後にだけ送る約束）は、これまでどおりすぐには送らない（その flush の後に止まったページは、自分のまとめ待ちで送る）。
  A progress reporter could leave a newer page unsent after a failed send: the batching wait fired while the send was still in flight and did nothing, so the page waited for the next `note`, `flush` or `close` (a timeout outlasts the batching wait, so this was the usual order). The batching wait is now re-armed after the failure (counted from when the page first waited, so it goes out at once once `maxWait` has passed). When only the failed page itself remains, or the page had already waited when `flush()` was called during the send (`flush` sends only after a success), nothing is sent right away, as before; a page noted after that flush gets its own batching wait.
- `prefetch(_:maxWidth:)` にキャッシュの枚数いっぱいの希望を渡し続けると、新しく届いた先読みが次に読むページを追い出し、そのページを開くたびに取り直していた（キャッシュにある希望のページを、古いまま残していた）。指示のたびに、持っている希望のページを近い順に新しくし、先に追い出されるのは表示し終えたページ、次に遠い希望のページになるようにした。
  Passing `prefetch(_:maxWidth:)` as many pages as the cache holds made each newly prefetched page push out the page to be read next, so opening it fetched it again on every page turn (wanted pages already in the cache were left as the oldest entries). Each instruction now refreshes the wanted pages already cached, nearest last, so pages already shown are evicted first, then the farthest wanted pages.

## [0.2.0] - 2026-10-19

### 追加 / Added

- `StackNestBookSession.cachedPageBytes`（キャッシュに持っているページのバイト数）と `bufferedResponseBytes`（受け取り中の本文のバイト数）。ホストのリソースの監視が、セッションのメモリを数えられる。
  `StackNestBookSession.cachedPageBytes` (bytes of pages kept in the cache) and `bufferedResponseBytes` (body bytes of responses still arriving), so host resource monitors can account for a session's memory.
- `StackNestProgressRegistry` の公開の `init()` と、登録簿を渡せる `StackNestProgressReporter` の `init(session:startPage:timing:registry:onFailure:)`・`init(startPage:timing:registry:send:onFailure:)`。ホストの試験が、役をプロセスで 1 つの `StackNestProgressRegistry.shared` に載せずに済む。`registry:` を取らない形はこれまでどおり `shared` に載せる。
  A public `StackNestProgressRegistry.init()` and `StackNestProgressReporter` initializers that take a registry (`init(session:startPage:timing:registry:onFailure:)` and `init(startPage:timing:registry:send:onFailure:)`), so host tests can keep their reporters out of the process-wide `StackNestProgressRegistry.shared`. The initializers without `registry:` still use `shared`.
- 終了時の送り切り `StackNestProgressRegistry.flushAllBlocking(timeout:)`。送信をメインスレッドの外で走らせて呼んだスレッドで待つので、`applicationShouldTerminate` から呼んで `.terminateNow` を返す。送り切りへ渡した役は、送り切れたかに関わらず `hasUnsentWork` が false になる。文書の例もこの形に改めた（`flushAll(timeout:completion:)` と `.terminateLater` の組み合わせは、`DispatchQueue.main.async` などメインキューの仕事の中から終了が求められると、アプリが終わらないまま止まる）。
  `StackNestProgressRegistry.flushAllBlocking(timeout:)` for flushing at quit: it runs the sends off the main thread and waits on the calling thread, so call it from `applicationShouldTerminate` and return `.terminateNow`. A reporter handed to it reports `hasUnsentWork` as false afterwards, whether or not its sends completed. The documented example now uses it (pairing `flushAll(timeout:completion:)` with `.terminateLater` hangs the app when termination is requested from inside a main-queue job, such as `DispatchQueue.main.async`).
- `StackNestBookSession.Configuration.maxConcurrentRequests`（既定 6）。セッションが同時に出す要求の上限。
  `StackNestBookSession.Configuration.maxConcurrentRequests` (6 by default), the most requests a session has in flight at once.

### 変更 / Changed

- 恒久的な失敗（認証の失敗・ライブラリのロック・本が無いなど）を受けた後のセッションは、ページ・manifest・表紙を要求を出さずに同じ失敗で返す（これまでは先読みだけを止め、ほかは毎回要求を出して同じ失敗を受けていた）。書き戻しはこれまでどおり要求を出す。
  After a permanent failure (unauthorized, library locked, book not found and so on), a session answers page, manifest and cover calls with that same error without a request (previously only prefetching stopped, and every other call made a request only to get the same failure). Progress write-backs still make their request.
- `Content-Length` を申告した応答は、その大きさ（`maxResponseBytes` まで）を先に確保してから受け取る。足していくだけのときの、大きなページを受け取る間の確保のし直し（一時に倍近く）と確保の余りが無くなる。
  Responses that announce `Content-Length` now allocate that size (up to `maxResponseBytes`) before the body arrives, avoiding repeated reallocation (briefly close to twice the size) and leftover capacity while large pages are received.
- `pageCacheBytes` の半分を超えるページは持たれず、読むたびに取り直されることを説明に書いた（既定では 32 MiB を超え 64 MiB までのページ）。
  Documented that pages larger than half of `pageCacheBytes` are never kept and are fetched again on every read (with the defaults, pages over 32 MiB and up to 64 MiB).
- セッションは、`book` のパスが StackNest の書く形（`/api/v1/libraries/<library>/books/<id>` と `/api/v1/relay/<relayID>`）のときだけ要求を出し、ほかは要求を出さずに `invalidReference` で断る（`init(contentsOf:)` は開く時点で断る）。書き換えた参照ファイルで、鍵の付いた要求を 127.0.0.1 の別のサービスへ送らせないため。ほかの形の基点へつなぐホストは `Configuration.allowsAnyBookPath` で外せる。
  A session makes requests only when the `book` path has one of the shapes StackNest writes (`/api/v1/libraries/<library>/books/<id>` and `/api/v1/relay/<relayID>`), and otherwise fails with `invalidReference` without a request (`init(contentsOf:)` refuses when opening), so a tampered reference file can't send token-carrying requests to another service on 127.0.0.1. Hosts that connect to a base of another shape can turn this off with `Configuration.allowsAnyBookPath`.
- 書き戻しの役は、送信を切り離したタスクで、送ると決めたその場（まとめ待ちの終わり・`flush()`・`close()` の中）で始める。これまではメインアクターのタスクの中で始めていたので、メインスレッドが空くまで送信が始まらなかった。送信の後始末（失敗の扱いと `onFailure`、次に送るページの判断）は、これまでどおりメインアクターで行う（次のページの送信も、同じく切り離したタスクで始まる）。送り先を差し替えた役（`init(startPage:timing:send:onFailure:)`）で、送り先自身がメインアクターで走るなら、その分はこれまでどおりメインスレッドを待つ。
  A progress reporter now starts each send in a detached task right when it decides to send (when the batching wait ends, or inside `flush()` or `close()`). It used to start the send inside a main-actor task, so the send did not begin until the main thread was free. The follow-up work (handling failures and calling `onFailure`, deciding to send the next waiting page) still runs on the main actor; that next send also starts in a detached task. With a custom sender (`init(startPage:timing:send:onFailure:)`) that itself runs on the main actor, that part still waits for the main thread.
- セッションは同時に出す要求を `maxConcurrentRequests` までに絞り、残りを自分の列で待たせて、書き戻し → 表示の要求 → 先読みの順に出す（列で待つ先読みに表示の要求が乗れば前へ出る。待つ人がいなくなった件は要求を出さずに外す）。`URLSession` の宛先ごとの接続の数も同じ値にする。これまでは要求をすべてすぐ `URLSession` へ渡していたので、多くのスレッドから一度にページを頼むと、宛先ごとの接続の数（macOS の既定 6）を超えた分が `URLSession` の中で順の決まらないまま待ち、表示の要求が先読みの後ろで時間切れになることがあった。列で待つ時間はこれまでどおり `waitLimit` に数える。遅い中継の本で一度に多くのページを頼むと、後の方は今も StackNest へ届かないまま `cannotConnect` で戻ることがある。
  A session now keeps at most `maxConcurrentRequests` requests in flight; the rest wait in its own queue and start in this order: progress write-backs, display requests, prefetches (a queued prefetch that a display request joins moves ahead, and a queued fetch whose waiters all leave is dropped without a request). `URLSession`'s per-host connection limit is set to the same value. Previously every request went to `URLSession` at once, so when many threads asked for pages together, those beyond the per-host limit (6 by default on macOS) waited inside `URLSession` in no set order, where display requests could time out behind prefetches. Time spent in the queue still counts toward `waitLimit`: when a slow relayed book is asked for many pages at once, the later ones can still fail with `cannotConnect` without reaching StackNest.

### 修正 / Fixed

- 2xx でない応答を、本文の大きさより先に状態コードで振り分けるようにした。大きな本文を申告した（または送ってきた）401・403・404 などが、一時的な `responseTooLarge` になっていた（認証の失敗や本が無いことが伝わらず、先読みも止まらなかった）。2xx でない応答の本文は受け取らない。
  Non-2xx responses are now classified by their status code before the body size limit applies. A 401, 403, 404 and so on that announced (or sent) a large body used to become the transient `responseTooLarge`, hiding the real failure and leaving prefetching running. The bodies of non-2xx responses are no longer read.
- `manifest(refresh: true)`（同期の顔も）と、`pages/{n}` の 404 の後の manifest の確かめが、呼ぶ前から飛んでいた manifest の要求に乗らないようにした。乗ると変わる前のページ数を受け取ることがあり、減ったページの 404 が `pageOutOfRange` ではなく `httpStatus(404)` になっていた。`refresh` を付けない読み出しは、これまでどおり飛んでいる要求に乗る。
  `manifest(refresh: true)` (on the blocking face too) and the manifest check after a `pages/{n}` 404 no longer join a manifest request that was already in flight before the call. Joining could return the page count from before a change, so a 404 for a removed page was reported as `httpStatus(404)` instead of `pageOutOfRange`. Reads without `refresh` still join a request in flight.

## [0.1.0] - 2026-10-18

### 追加 / Added

- 参照ファイル（`.stacknestbook`・版 1）の型 `StackNestBookReference` と検査・作る側の `encodedJSON()`・manifest の型。
  The `.stacknestbook` reference file (version 1) type `StackNestBookReference` with validation, the producer's `encodedJSON()`, and the manifest type.
- `Info.plist` の対応の宣言 `StackNestViewerSupport` の解釈と自己点検、名乗り `X-StackNest-Viewer`（`kit=` 付き）。
  Interpretation and self-check of the `StackNestViewerSupport` declaration in `Info.plist`, and the `X-StackNest-Viewer` header with `kit=`.
- エラーの型 `StackNestViewerError` と、英日の既定の文言。
  The `StackNestViewerError` type with default English and Japanese messages.
- 本のセッション `StackNestBookSession`: manifest・ページ・表紙・書き戻し・先読み・メモリのキャッシュ。既定では `127.0.0.1` と `::1` にしかつながない。
  `StackNestBookSession` for the manifest, pages, cover, progress, prefetching and an in-memory cache; connects only to `127.0.0.1` and `::1` by default.
- 同期の読み出し API を持つビューアのための `StackNestBlockingReader`。
  `StackNestBlockingReader` for viewers with a synchronous reading API.
- 読書位置の書き戻し `StackNestProgressReporter` と、終了時の送り切り `StackNestProgressRegistry`。
  `StackNestProgressReporter` for writing the reading position back, and `StackNestProgressRegistry` for flushing at quit.
- 試験の道具 `StackNestViewerKitTesting`（`URLProtocol` の見立てとサンプル）。
  `StackNestViewerKitTesting` with a `URLProtocol` stub server and samples.
- 形式の文書（日英）とサンプルの参照ファイル、DocC の手引き。
  The format document in Japanese and English, sample reference files, and DocC guides.
- 手元で試すための `stacknest-fake-server` と `stacknest-kit-probe`（`Samples`）。
  `stacknest-fake-server` and `stacknest-kit-probe` for trying the kit locally (`Samples`).
