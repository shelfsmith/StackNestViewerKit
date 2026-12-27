# 本の開き直し / Reopening Books

保存しておいた券で、StackNest が前に渡した本をビューアの履歴などから開き直す。

Reopening a book StackNest handed over earlier, from the viewer's history for example, with a saved ticket.

## 券を保存する / Saving the Ticket

参照ファイルの鍵は 30 日で切れるので、後から開き直すには ``StackNestBookReference/reopenTicket`` を使う。券は `Codable` で、
本の記録と一緒に保存できる。券が付くのは、対応した版の StackNest で外部ビューアからの開き直しが許可されていて、本がこの Mac の
ライブラリにあるときだけで、ほかでは nil になる。本を開くたびに、保存してある券を新しい券に置き換える。

The reference file's token expires after 30 days, so use ``StackNestBookReference/reopenTicket`` to reopen a book
later. The ticket is `Codable` and can be saved with the viewer's record of the book. There is one only when a version
of StackNest that supports reopening allows it for external viewers and the book is in a library on this Mac;
otherwise it is nil. Replace the saved ticket with the new one each time the book opens.

```swift
import StackNestViewerKit

/// 履歴の 1 件。 / One history entry.
struct HistoryEntry: Codable {
    var title: String
    var bookIdentity: String?
    var reopenTicket: StackNestReopenTicket?
}

func historyEntry(for session: StackNestBookSession) async throws -> HistoryEntry {
    let manifest = try await session.manifest()
    return HistoryEntry(
        title: session.reference.title, bookIdentity: manifest.bookIdentity,
        reopenTicket: session.reference.reopenTicket)
}
```

券は秘密として扱い、共有や書き出しの対象にしない（<doc:Security>）。

Treat the ticket as a secret and leave it out of anything shared or exported (see <doc:Security>).

## 開き直す / Reopening

``StackNestReopener/reopen(_:)`` を、利用者の操作からだけ呼ぶ。本の中のリンクや、ほかのアプリから渡された値では呼ばない。
本は戻り値ではなく、いつもの受け渡しと同じく、新しい参照ファイルを「開く」頼み（`application(_:open:)`）として届く。

Call ``StackNestReopener/reopen(_:)`` only in response to a user action, never for links inside a book or values
passed in by other apps. The book isn't returned: it arrives like any other handoff, as a request to open a new
reference file (`application(_:open:)`).

```swift
import StackNestViewerKit

/// 知らせる文を返す（nil なら何も出さない）。 / Returns a notice to show, or nil.
func reopen(_ ticket: StackNestReopenTicket, with reopener: StackNestReopener) async -> String? {
    do {
        let outcome = try await reopener.reopen(ticket)
        return outcome == .preparing ? "StackNest が本を用意しています。" : nil
    } catch let error as StackNestReopenError {
        return error.message()  // 既定の英日の文言 / The default English or Japanese message
    } catch {
        return nil  // 取り消し / Cancelled
    }
}
```

- StackNest が動いていなければ、前面に出さずに起動し、つながるまで送り直す。起動したとき、または StackNest が起動の途中だと
  答えたときは `launchLimit`（既定 30 秒）、動いているのにつながらないときは `runningLimit`（既定 5 秒）で諦める。
- 起動すると、StackNest のふだんの起動と同じことが起きる（前回のライブラリの窓や解錠の画面が出ることがある）。ビューアからは
  設定が見えないので、開き直しが許可されていなくても StackNest は起動する。
- 渡し直せるのは、StackNest で開いていて解錠済みのライブラリの本だけ。
- 呼び出しの Task を取り消すと、待ちと送り直しをやめて `CancellationError` を投げる。StackNest に届いた頼みは止まらないので、
  取り消しや時間切れの後に本が届くことがある。いつもの「開く」として扱う。

- If StackNest isn't running, the kit launches it without bringing it to the front and resends until it can connect.
  It gives up after `launchLimit` (30 seconds by default) when it launched StackNest or StackNest answered that it is
  starting, and after `runningLimit` (5 seconds by default) when StackNest is running but can't be reached.
- Launching StackNest does what it always does at startup (windows of the last library or an unlock screen may
  appear). The viewer can't see StackNest's settings, so StackNest launches even if reopening isn't allowed.
- Only books in a library that is open and unlocked in StackNest can be handed over again.
- Cancelling the calling task stops the waiting and resending and throws `CancellationError`. A request that already
  reached StackNest isn't stopped, so the book can still arrive after a cancellation or timeout. Treat it as an
  ordinary open.

## エラーの扱い / Handling Errors

``StackNestReopenError`` もコードを持つ構造体なので、`default` を必ず書く。文言は `message(language:appName:)` が英日で持つ。
StackNest のポートが変わった古い券は `unreachable` になる。StackNest から本を一度開けば、新しい券に替わる。

``StackNestReopenError`` is also a struct with a code, so always include `default`. `message(language:appName:)` has
the English and Japanese messages. A ticket from before StackNest's port changed fails with `unreachable`; opening the
book from StackNest once gives you a new ticket.

```swift
import StackNestViewerKit

/// この券では、もう開き直せないか。 / Whether this ticket can no longer reopen the book.
func shouldDiscardTicket(after error: StackNestReopenError) -> Bool {
    switch error.code {
    case .invalidTicket, .bookNotFound:
        return true
    default:
        return false  // 設定・ロック・接続などは、後で直ることがある / Settings, locks and connections can recover
    }
}
```

## 通信を XPC に出す / Networking Through XPC

通信を別のプロセスに任せるビューアは、``StackNestBookSession`` と同じく `makeURLSessionConfiguration` で `URLSession` の
設定を差し替える（自分の `URLProtocol` を `protocolClasses` に入れるなど）。通信の許可リストには
`POST /api/v1/viewer/reopen`（クエリなし）を足す。

Viewers that leave networking to another process replace the `URLSession` configuration with
`makeURLSessionConfiguration`, as with ``StackNestBookSession`` (for example, by putting their own `URLProtocol` in
`protocolClasses`). Add `POST /api/v1/viewer/reopen` (without a query) to the list of allowed requests.

```swift
import Foundation
import StackNestViewerKit

func makeReopener(
    routedBy makeConfiguration: @escaping @Sendable () -> URLSessionConfiguration
) -> StackNestReopener {
    var configuration = StackNestReopener.Configuration()
    configuration.makeURLSessionConfiguration = makeConfiguration
    return StackNestReopener(configuration: configuration)
}
```

- 接続を拒まれたことは `URLError(.cannotConnectToHost)` のまま返す。StackNest の起動と送り直しは、このエラーのときだけ行う。
  ほかの通信のエラーは、すぐ `unreachable` になる。
- 2xx でない応答も、状態コード・本文・`Retry-After` をそのまま返す。断った理由は本文に入っている。

- Report a refused connection as `URLError(.cannotConnectToHost)`. The kit launches StackNest and resends only for that
  error; any other transport error fails with `unreachable` at once.
- Pass non-2xx responses through with their status code, body and `Retry-After`. The body carries the reason for a refusal.

## 試験 / Testing

`StackNestViewerKitTesting` の `StackNestStubServer` は、開き直しの頼みにも答える。

- 役は `StackNestReopener(configuration: stub.reopenConfiguration())` で作る。見立てにだけつながり、実物の StackNest を起動しない。
- 券は `stub.reference().with(reopenTicketToken: stub.reopenTicketToken)` の `reopenTicket` から得る。
- 応答は `onReopen(_:)` で決める（既定は 200 `handedOver`）。届いた頼みは `reopenRequests` で見る。
- 起動を試すときは、設定の `launcher` を ``StackNestLauncher/init(isRunning:launch:)`` で差し替える。

`StackNestStubServer` in `StackNestViewerKitTesting` also answers reopen requests.

- Build the reopener with `StackNestReopener(configuration: stub.reopenConfiguration())`. It talks only to the stub and
  never launches the real StackNest.
- Get a ticket from the `reopenTicket` of `stub.reference().with(reopenTicketToken: stub.reopenTicketToken)`.
- Set the responses with `onReopen(_:)` (200 `handedOver` by default), and look at what arrived in `reopenRequests`.
- To test launching, replace the configuration's `launcher` using ``StackNestLauncher/init(isRunning:launch:)``.

開発中の StackNest など、場所を決めた版で試すときは ``StackNestLauncher/application(at:)`` を渡す。その場所に StackNest が
無ければ、何も起動せずに `notInstalled` になる。`url` には、利用者やほかのアプリから渡された値を使わない。

To try a StackNest at a given location, such as a development build, pass ``StackNestLauncher/application(at:)``. It
fails with `notInstalled`, launching nothing, unless StackNest is there. Don't pass a `url` that came from the user or
another app.

```swift
import Foundation
import StackNestViewerKit

func makeReopener(launchingStackNestAt url: URL) -> StackNestReopener {
    var configuration = StackNestReopener.Configuration()
    configuration.launcher = .application(at: url)
    return StackNestReopener(configuration: configuration)
}
```
