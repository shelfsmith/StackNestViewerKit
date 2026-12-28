# 本の開き直し / Reopening Books

保存しておいた券で、StackNest が前に渡した本をビューアの履歴などから開き直す。

Reopening a book StackNest handed over earlier, from the viewer's history for example, with a saved ticket.

## 券を保存する / Saving the Ticket

参照ファイルの鍵は 30 日で切れるので、後から開き直すには ``StackNestBookReference/reopenTicket`` を使う。券は `Codable` で、
本の記録と一緒に保存できる。券が付くのは、対応した版の StackNest で外部ビューアからの開き直しが許可されていて、本がこの Mac の
ライブラリにあるときだけで、ほかでは nil になる。

本を開くたびに、保存してある券を、参照ファイルに載っている券と置き換える。参照ファイルに券が無いときは、前の券を
残す（開き直しの許可がオフの間は券が付かないが、オンに戻すと前の券がまた使える）。券は、読めなくても履歴の 1 件が
失われないように、`try?` で読む。

The reference file's token expires after 30 days, so use ``StackNestBookReference/reopenTicket`` to reopen a book
later. The ticket is `Codable` and can be saved with the viewer's record of the book. There is one only when a version
of StackNest that supports reopening allows it for external viewers and the book is in a library on this Mac;
otherwise it is nil.

Each time the book opens, replace the saved ticket with the one in the reference file. When the file has no ticket, keep
the saved one (there is no ticket while reopening is turned off, but earlier tickets work again once it is turned back on).
Decode the ticket with `try?`, so that a damaged ticket doesn't cost you the whole history entry.

```swift
import StackNestViewerKit

/// 履歴の 1 件。 / One history entry.
struct HistoryEntry: Codable {
    var title: String
    var bookIdentity: String?
    var reopenTicket: StackNestReopenTicket?
}

extension HistoryEntry {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        bookIdentity = try container.decodeIfPresent(String.self, forKey: .bookIdentity)
        // 券が壊れていても、1 件は読む。 / Keep the entry even if the ticket is damaged.
        reopenTicket = try? container.decode(StackNestReopenTicket.self, forKey: .reopenTicket)
    }
}

/// 開いた本を履歴に書く。 / Records an opened book in the history.
func record(_ session: StackNestBookSession, in history: inout [HistoryEntry], identity: String?) {
    let reference = session.reference
    if let identity, let index = history.firstIndex(where: { $0.bookIdentity == identity }) {
        history[index].title = reference.title
        // 新しい券が無ければ、前の券を残す。 / Keep the saved ticket when there is no new one.
        history[index].reopenTicket = reference.reopenTicket ?? history[index].reopenTicket
    } else {
        history.append(HistoryEntry(
            title: reference.title, bookIdentity: identity, reopenTicket: reference.reopenTicket))
    }
}
```

`identity` には ``StackNestBookManifest/bookIdentity`` を渡す。届いた参照ファイルと履歴の 1 件は、この値で突き合わせる
（参照ファイルのパスと `book` の URL は、渡し直すたびに変わりうる）。

Pass ``StackNestBookManifest/bookIdentity`` as `identity`, and use it to match an arriving reference file to a history
entry (the file's path and the `book` URL can change with every handoff).

券は秘密として扱い、共有や書き出しの対象にしない（<doc:Security>）。

Treat the ticket as a secret and leave it out of anything shared or exported (see <doc:Security>).

## 開き直す / Reopening

``StackNestReopener/reopen(_:)`` を、利用者の操作からだけ呼ぶ。本の中のリンクや、ほかのアプリから渡された値では呼ばない。
本は戻り値ではなく、いつもの受け渡しと同じく、新しい参照ファイルを「開く」頼み（`application(_:open:)`）として届く。
`reopen(_:)` が戻る前に届くこともあるので、戻るのを待ってから受け取る作りにしない。

Call ``StackNestReopener/reopen(_:)`` only in response to a user action, never for links inside a book or values
passed in by other apps. The book isn't returned: it arrives like any other handoff, as a request to open a new
reference file (`application(_:open:)`). It can arrive before `reopen(_:)` returns, so don't wait for the return
before accepting it.

部品が持つのは失敗の文だけで、`preparing` のときの文はビューアが用意する。

The kit has messages for failures only; the viewer supplies its own text for `preparing`.

```swift
import StackNestViewerKit

/// 知らせる文を返す（nil なら何も出さない）。 / Returns a notice to show, or nil.
func reopen(_ ticket: StackNestReopenTicket, with reopener: StackNestReopener) async -> String? {
    do {
        let outcome = try await reopener.reopen(ticket)
        guard outcome == .preparing else { return nil }
        // この文はビューアが用意する。 / The viewer supplies this text.
        return StackNestLanguage.preferred == .japanese
            ? "StackNest が本を用意しています。" : "StackNest is preparing the book."
    } catch let error as StackNestReopenError {
        return error.message()  // 既定の英日の文言 / The default English or Japanese message
    } catch {
        return nil  // 取り消し / Cancelled
    }
}
```

- StackNest が動いていなければ、前面に出さずに起動し、つながるまで送り直す。起動したとき、または StackNest が起動の途中だと
  答えたときは `launchLimit`（既定 30 秒）、動いているのにつながらないときは `runningLimit`（既定 5 秒）で諦める。
- 上限の直前に出した要求の答えも待つので、最悪では上限に `requestTimeout`（既定 20 秒）を足したくらい戻らない（既定では
  50 秒ほど）。待つ間は進行を表示し、利用者が取り消せるようにすることを勧める。
- 起動すると、StackNest のふだんの起動と同じことが起きる（前回のライブラリの窓や解錠の画面が出ることがある）。ビューアからは
  設定が見えないので、開き直しが許可されていなくても StackNest は起動する。
- 渡し直せるのは、StackNest で開いていて解錠済みのライブラリの本だけ。
- 呼び出しの Task を取り消すと、待ちと送り直しをやめて `CancellationError` を投げる。StackNest に届いた頼みは止まらないので、
  取り消しや時間切れの後に本が届くことがある。いつもの「開く」として扱う。始まった StackNest の起動も止まらない。

- If StackNest isn't running, the kit launches it without bringing it to the front and resends until it can connect.
  It gives up after `launchLimit` (30 seconds by default) when it launched StackNest or StackNest answered that it is
  starting, and after `runningLimit` (5 seconds by default) when StackNest is running but can't be reached.
- The answer to a request sent just before the limit is still awaited, so in the worst case the call takes about the
  limit plus `requestTimeout` (20 seconds by default) to return, around 50 seconds with the defaults. Show progress
  while waiting, and let the user cancel.
- Launching StackNest does what it always does at startup (windows of the last library or an unlock screen may
  appear). The viewer can't see StackNest's settings, so StackNest launches even if reopening isn't allowed.
- Only books in a library that is open and unlocked in StackNest can be handed over again.
- Cancelling the calling task stops the waiting and resending and throws `CancellationError`. A request that already
  reached StackNest isn't stopped, so the book can still arrive after a cancellation or timeout. Treat it as an
  ordinary open. A launch of StackNest that has begun isn't stopped either.

## エラーの扱い / Handling Errors

``StackNestReopenError`` もコードを持つ構造体なので、`default` を必ず書く。文言は `message(language:appName:)` が英日で持つ。
StackNest のポートが変わった古い券は `unreachable` になる（前のポートで別のサーバが待ち受けていれば、`unsupported` などに
なる）。StackNest から本を一度開けば、新しい券に替わる。

``StackNestReopenError`` is also a struct with a code, so always include `default`. `message(language:appName:)` has
the English and Japanese messages. A ticket from before StackNest's port changed fails with `unreachable` (or
with `unsupported`, for example, when another server is listening on the previous port). Opening the book from StackNest
once gives you a new ticket.

`tooManyRequests` のときは、`retryAfter` の時間（無ければ 1 分ほど）が過ぎるまで、もう一度頼まない。部品は自動では送り直さない。

After `tooManyRequests`, don't ask again until `retryAfter` has passed (about a minute if it is nil). The kit doesn't
resend the request by itself.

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

- 接続を拒まれたことは `URLError(.cannotConnectToHost)` のまま返す。StackNest の起動と送り直しは、このエラーのときに行う。
  `URLError(.networkConnectionLost)` のときは、部品が券のポートに実際につないでみて、待ち受けが無ければ同じように扱う
  （macOS 27.3 では、接続を拒まれてもこのエラーになることがある）。起動した後、最初の応答が来るまでは、確かめずに送り直す。
  ほかの通信のエラーは、すぐ `unreachable` になる。
- `com.apple.security.network.client` の無いビューアでは、部品はポートを確かめられず、`networkConnectionLost` は `unreachable`
  になる。通信を任せたプロセスの側でポートにつないでみて、待ち受けが無ければ `cannotConnectToHost` に直して返す。
- 2xx でない応答も、状態コード・本文・`Retry-After` をそのまま返す。断った理由は本文に入っている。
- 要求を `dump` やログに出さない。`Authorization` に、期限の無い券が入っている。

- Report a refused connection as `URLError(.cannotConnectToHost)`. The kit launches StackNest and resends for that error.
  For `URLError(.networkConnectionLost)`, the kit tries connecting to the ticket's port itself and does the same if nothing
  is listening (macOS 27.3 can report a refused connection this way). After launching StackNest and until its first
  response, the kit resends without that check. Any other transport error fails with `unreachable` at once.
- In a viewer without `com.apple.security.network.client`, the kit can't check the port, so `networkConnectionLost` fails
  with `unreachable`. In the process that does the networking, try connecting to the port yourself, and return
  `cannotConnectToHost` instead if nothing is listening.
- Pass non-2xx responses through with their status code, body and `Retry-After`. The body carries the reason for a refusal.
- Don't `dump` or log the request. Its `Authorization` header contains the ticket, which has no expiry.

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
無ければ、何も起動せずに `notInstalled` になる。`url` には、利用者やほかのアプリから渡された値を使わない。サンドボックスの
アプリからは、`/Applications` の外にある StackNest の中身を読めず、起動できない（`notInstalled` になる）ことがある。その場合は、
その場所の読み取りの権限が要る。

To try a StackNest at a given location, such as a development build, pass ``StackNestLauncher/application(at:)``. It
fails with `notInstalled`, launching nothing, unless StackNest is there. Don't pass a `url` that came from the user or
another app. A sandboxed app may be unable to read a StackNest outside `/Applications`, and so fail to launch it (with
`notInstalled`); it then needs read access to that location.

```swift
import Foundation
import StackNestViewerKit

func makeReopener(launchingStackNestAt url: URL) -> StackNestReopener {
    var configuration = StackNestReopener.Configuration()
    configuration.launcher = .application(at: url)
    return StackNestReopener(configuration: configuration)
}
```
