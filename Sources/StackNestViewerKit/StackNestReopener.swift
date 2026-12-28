import Foundation

/// 開き直しの頼みの結果。 / The result of a reopen request.
public struct StackNestReopenOutcome: RawRepresentable, Sendable, Hashable {
    /// 結果を表す文字列。 / The string that names the outcome.
    public let rawValue: String

    /// 文字列から結果を作る。 / Creates an outcome from a string.
    public init(rawValue: String) { self.rawValue = rawValue }

    /// StackNest が本を渡し直した。 / StackNest handed the book over.
    public static let handedOver = StackNestReopenOutcome(rawValue: "handedOver")
    /// StackNest が本を用意している。用意が終わると渡される。 / StackNest is preparing the book and will hand it over when ready.
    public static let preparing = StackNestReopenOutcome(rawValue: "preparing")
}

/// 保存しておいた券（`StackNestReopenTicket`）で、同じ Mac の StackNest に本を渡し直してもらう。
///
/// StackNest が動いていなければ起動し、起動の途中なら待って送り直す。本は `reopen(_:)` の戻り値ではなく、いつもの
/// 受け渡しと同じく、新しい参照ファイルを「開く」頼みとして届く。
///
/// 利用者の操作からだけ呼ぶ。本の中のリンクや、ほかのアプリから渡された値では呼ばない。券は
/// `http://127.0.0.1:<券のポート>` の StackNest にだけ送り、リダイレクトに付いて行かず、プロキシも使わない。
///
/// Asks StackNest on the same Mac to hand over a book again, using a saved ticket (`StackNestReopenTicket`).
///
/// It launches StackNest if it isn't running, and waits and resends while StackNest is starting. The book doesn't come
/// back from `reopen(_:)`: it arrives like any other handoff, as a request to open a new reference file.
///
/// Call it only in response to a user action, never for links inside a book or values passed in by other apps. The
/// ticket is sent only to StackNest at `http://127.0.0.1:<the ticket's port>`; redirects and proxies are never used.
public final class StackNestReopener: Sendable {
    /// 頼み方の設定。 / Reopen settings.
    public struct Configuration: Sendable {
        /// 1 回の要求の無通信の時間切れ。時間切れになった頼みは、StackNest に届いているかもしれないので送り直さない。
        /// 10 秒より短くしない。StackNest は本の用意が 10 秒を超えると `preparing` を返すので、短いと、用意に時間の
        /// かかる本が `.unreachable` になり、その後で本が届く。
        ///
        /// Per-request idle timeout. A request that timed out isn't resent, because StackNest may have received it.
        /// Don't make it shorter than 10 seconds: StackNest answers `preparing` once preparing a book takes more than
        /// 10 seconds, so with a shorter timeout a slow book fails with `.unreachable` and then arrives anyway.
        public var requestTimeout: Duration = .seconds(20)
        /// StackNest を起動したとき、または StackNest が起動の途中だと答えたときに、送り直しを続ける上限。`reopen(_:)` を
        /// 呼んだ時刻から数え、要求にかかった時間も含む。起動の処理が戻らなくても、この上限で諦める。
        /// 上限の前に出した要求の答えは、上限を過ぎても待つ。
        ///
        /// How long to keep resending after launching StackNest, or once StackNest answers that it is starting. It is
        /// counted from the call to `reopen(_:)` and includes the time requests take. It applies even if the launch
        /// step hasn't returned. The answer to a request sent before the limit is still awaited after it.
        public var launchLimit: Duration = .seconds(30)
        /// StackNest が動いているのに接続できないときに、送り直しを続ける上限（数え方は `launchLimit` と同じ）。
        ///
        /// How long to keep resending when StackNest is running but can't be reached (counted like `launchLimit`).
        public var runningLimit: Duration = .seconds(5)
        /// 名乗り（nil なら `Bundle.main` から。`format=` は常にこの部品が読める最新の版）。
        ///
        /// The identification (nil means `Bundle.main`; `format=` is always the newest version this kit reads).
        public var identification: StackNestViewerIdentification? = nil
        /// `URLSession` の設定を作る口。キャッシュ・クッキー・資格情報の保管とプロキシは、ここで何を返しても外す。
        ///
        /// Makes the `URLSessionConfiguration`. Caches, cookies, credential storage and proxies are always removed from
        /// whatever it returns.
        public var makeURLSessionConfiguration: @Sendable () -> URLSessionConfiguration = { .ephemeral }
        /// StackNest の起動の処理。 / How StackNest is launched.
        public var launcher: StackNestLauncher = .system
        /// 送り直しの前の待ち（試験が差し替える）。
        var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        /// 127.0.0.1 のこのポートへの接続が拒まれるか（試験と見立てが差し替える）。
        package var refusesConnections: @Sendable (_ port: Int) async -> Bool = { await LoopbackPort.refusesConnections($0) }
        /// 上限を数える時計（試験が差し替える）。
        var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }

        public init() {}
    }

    /// 応答の本文の上限。
    static let maxResponseBytes = 64 << 10
    /// 接続できないときの送り直しの間隔。
    static let refusedInterval: Duration = .milliseconds(500)
    /// 同時に出す要求の上限。
    static let maxConcurrentRequests = 6

    private let configuration: Configuration
    private let viewerHeader: String
    private let urlSession: URLSession
    private let delegate: SessionDelegate

    /// 頼む役を作る（要求も起動もまだしない）。 / Creates a reopener. Nothing is sent or launched yet.
    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
        let format = StackNestFormat.supportedVersions.max() ?? 1
        let base = configuration.identification ?? .forMainBundle(format: format)
        viewerHeader = StackNestViewerIdentification(
            bundleIdentifier: base.bundleIdentifier, version: base.version, format: format, kitVersion: base.kitVersion
        ).headerValue
        let delegate = SessionDelegate()
        self.delegate = delegate
        urlSession = URLSession(
            configuration: StackNestBookSession.hardened(
                configuration.makeURLSessionConfiguration(), waitLimit: configuration.requestTimeout,
                maxConcurrentRequests: Self.maxConcurrentRequests),
            delegate: delegate, delegateQueue: nil)
    }

    deinit {
        urlSession.invalidateAndCancel()
    }

    /// 本を渡し直すよう StackNest に頼む。失敗は `StackNestReopenError`、取り消しは `CancellationError`。
    ///
    /// 取り消すと、起動の処理が戻っていなくても、待ちと送り直しをやめてすぐ戻る。すでに StackNest に
    /// 届いた頼みは止まらないので、取り消した後や時間切れの後に本が届くことがある（いつもの「開く」として扱ってよい）。
    ///
    /// Asks StackNest to hand the book over again. Throws `StackNestReopenError` on failure and `CancellationError` when
    /// cancelled.
    ///
    /// Cancelling stops the waiting and resending and returns at once, even if the launch step hasn't
    /// returned. A request that already reached StackNest isn't stopped, so the book can still arrive after a
    /// cancellation or timeout (treat it as an ordinary open).
    public func reopen(_ ticket: StackNestReopenTicket) async throws -> StackNestReopenOutcome {
        guard let request = makeRequest(for: ticket) else { throw StackNestReopenError(.handoffFailed) }
        let start = configuration.now()
        var limit = configuration.runningLimit
        var hasSeenStarting = false
        var launch: LaunchAttempt?
        // 抜けた後の起動の結果は、もう誰も使わない。
        defer { launch?.cancel() }
        while true {
            try Task.checkCancellation()
            let delay: Duration
            let giveUp: StackNestReopenError
            var reply = Self.classify(await send(request))
            if case .connectionLost = reply {
                try Task.checkCancellation()
                // 起動した後、最初の答えが来るまでは、口が立つのを待つ途中。ポートを見る間に口が立つことがあるので、
                // 見ずに送り直す。
                var isRefused = launch != nil && !hasSeenStarting
                if !isRefused {
                    isRefused = await configuration.refusesConnections(ticket.port)
                    try Task.checkCancellation()
                }
                reply = isRefused ? .refused : .finished(.failure(.init(.unreachable)))
            }
            switch reply {
            case .finished(let result):
                return try result.get()
            case .cancelled:
                // 呼び出しが取り消されていないのに、差し込まれた通信の側が取り消しを返すことがある。黙って終わらせない。
                try Task.checkCancellation()
                throw StackNestReopenError(.unreachable)
            case .starting(let retryAfter):
                hasSeenStarting = true
                limit = configuration.launchLimit
                delay = retryAfter
                giveUp = StackNestReopenError(.startupTimedOut)
            case .connectionLost, .refused:  // `.connectionLost` は上で置き換えたので、ここには来ない。
                // 起動するまで、接続不可のたびに見る（終了の途中の StackNest は、しばらく動いていると見える）。
                // 起動は 1 回だけ。起動の途中だと答えた後は、動いているのが分かっているので見ない。
                if !hasSeenStarting, launch == nil {
                    if await !configuration.launcher.isRunning() {
                        try Task.checkCancellation()
                        launch = LaunchAttempt(configuration.launcher)
                        limit = configuration.launchLimit
                    }
                }
                delay = Self.refusedInterval
                giveUp = StackNestReopenError(.unreachable)
            }
            try Task.checkCancellation()
            // 起動に失敗していたら、上限を待たずに返す。起動の途中だと答えた後は、StackNest が動いているので見ない。
            if !hasSeenStarting, let failure = launch?.failure { throw failure }
            let remaining = limit - start.duration(to: configuration.now())
            guard remaining > .zero else { throw giveUp }
            try await configuration.sleep(min(delay, remaining))
            try Task.checkCancellation()
            if !hasSeenStarting, let failure = launch?.failure { throw failure }
            guard start.duration(to: configuration.now()) <= limit else { throw giveUp }
        }
    }

    // MARK: - 要求

    /// 要求の組み立て（ここ 1 か所）。宛先は 127.0.0.1 に固定し、券からはポートだけを使う。
    private func makeRequest(for ticket: StackNestReopenTicket) -> URLRequest? {
        guard let url = URL(string: "http://127.0.0.1:\(ticket.port)/api/v1/viewer/reopen") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = configuration.requestTimeout.timeInterval
        request.setValue("Bearer \(ticket.token)", forHTTPHeaderField: "Authorization")
        request.setValue(viewerHeader, forHTTPHeaderField: StackNestViewerIdentification.headerName)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"version":1}"#.utf8)
        return request
    }

    private func send(_ request: URLRequest) async -> ResponseSink.Outcome {
        let task = urlSession.dataTask(with: request)
        let gate = StartGate()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<ResponseSink.Outcome, Never>) in
                delegate.register(
                    ResponseSink(limit: Self.maxResponseBytes, readsErrorBodies: true) { continuation.resume(returning: $0) },
                    for: task)
                if !gate.start(task) {
                    // 始めていない要求の完了は知らされるとは限らないので、受け皿を外して自分で再開する。
                    delegate.unregister(task)
                    task.cancel()
                    var outcome = ResponseSink.Outcome()
                    outcome.error = URLError(.cancelled)
                    continuation.resume(returning: outcome)
                }
            }
        } onCancel: {
            gate.cancel(task)
        }
    }

    // MARK: - 応答の振り分け

    private enum Reply {
        case finished(Result<StackNestReopenOutcome, StackNestReopenError>)
        /// 起動の途中（この秒数の後に送り直す）。
        case starting(Duration)
        /// 接続できない（頼みは届いていない）。
        case refused
        /// 接続が切れた。macOS 27.3 では、接続を拒まれたときもこのエラーで届くことがあるので、ポートを見て決める。
        case connectionLost
        case cancelled
    }

    /// 送り直すのは、頼みが受け付けられていないと分かる `.refused` と `.starting`、待ち受けが無いと確かめたか、
    /// 起動して最初の答えを待つ間の `.connectionLost` だけ。
    private static func classify(_ outcome: ResponseSink.Outcome) -> Reply {
        // 上限を超えて自分で打ち切ったときも `error` は取り消しになるので、先に見る。
        if outcome.exceededLimit { return .finished(.failure(.init(codeWithoutReason(outcome.statusCode)))) }
        if let error = outcome.error {
            switch (error as? URLError)?.code {
            case .cancelled?: return .cancelled
            case .cannotConnectToHost?: return .refused
            case .networkConnectionLost?: return .connectionLost
            default: return .finished(.failure(.init(.unreachable)))
            }
        }
        let status = outcome.statusCode ?? 0
        let body = (try? JSONSerialization.jsonObject(with: outcome.data)) as? [String: Any]
        switch status {
        case 200, 202:
            let result = (body?["result"] as? String).map(StackNestReopenOutcome.init(rawValue:))
            guard let result, result == .handedOver || result == .preparing else { break }
            return .finished(.success(result))
        case 400..<600:
            guard let reason = body?["reason"] as? String else {
                return .finished(.failure(.init(codeWithoutReason(status))))
            }
            if status == 503, reason == "starting" { return .starting(retryDelay(outcome.retryAfter)) }
            let code = StackNestReopenError.Code(rawValue: reason)
            if code == .tooManyRequests {
                let wait = retrySeconds(outcome.retryAfter).map { Duration.seconds(min(max($0, 1), 3600)) }
                return .finished(.failure(.init(code, retryAfter: wait)))
            }
            return .finished(.failure(.init(serverCodes.contains(code) ? code : .handoffFailed)))
        default:
            break
        }
        return .finished(.failure(.init(.handoffFailed)))
    }

    /// 理由の符号を読めない応答のコード。401・404 は、開き直しの道を知らない古い StackNest か、前のポートにいる別のサーバ。
    private static func codeWithoutReason(_ status: Int?) -> StackNestReopenError.Code {
        status == 401 || status == 404 ? .unsupported : .handoffFailed
    }

    /// StackNest が返す符号。部品の側だけのコード（`notInstalled` など）は、応答に書かれていても受けない。
    private static let serverCodes: Set<StackNestReopenError.Code> = [
        .invalidTicket, .disabled, .tooManyRequests, .libraryNotOpen, .libraryLocked, .bookNotFound, .viewerChanged,
        .handoffFailed,
    ]

    /// `Retry-After` の秒数を 1〜5 秒に収める。秒数として読めなければ 1 秒。
    private static func retryDelay(_ header: String?) -> Duration {
        .seconds(min(max(retrySeconds(header) ?? 1, 1), 5))
    }

    /// `Retry-After` の秒数。秒数として読めなければ nil。
    private static func retrySeconds(_ header: String?) -> Int? {
        let text = header?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty, text.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else {
            return nil
        }
        // 数字だけなのに読めないのは、桁があふれたとき。
        return Int(text) ?? .max
    }

    var urlSessionConfigurationForTesting: URLSessionConfiguration { urlSession.configuration }
}

/// 1 回の起動。別の Task で走らせ、戻るのを待たない（macOS の確認画面が出ると長く戻らないことがあり、待つと
/// 取り消しと上限が効かなくなる）。失敗だけを覚えておき、`reopen` が送り直しの合間に見る。
private final class LaunchAttempt: Sendable {
    private let result = FailureBox()
    private let task: Task<Void, Never>

    init(_ launcher: StackNestLauncher) {
        task = Task { [result] in
            do {
                // 走り出す前に `reopen` が抜けていたら、起動しない。
                try Task.checkCancellation()
                try await launcher.launch()
            } catch {
                result.set(error is StackNestReopenError || error is CancellationError
                           ? error : StackNestReopenError(.unreachable))
            }
        }
    }

    /// 起動が失敗で終わっていれば、`reopen` が投げるエラー。
    var failure: (any Error)? { result.value }

    func cancel() { task.cancel() }

    private final class FailureBox: @unchecked Sendable {
        private let lock = NSLock()
        private var error: (any Error)?

        var value: (any Error)? { lock.withLock { error } }
        func set(_ error: any Error) { lock.withLock { self.error = error } }
    }
}

/// 要求を始めるのと取り消すのの、どちらが先かを決める。始める前に取り消されたら始めない。
private final class StartGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isStarted = false
    private var isCancelled = false

    /// 始めたら true。`resume()` は要求を `URLSession` の列へ渡すだけで、delegate を同期に呼ばない。
    func start(_ task: URLSessionTask) -> Bool {
        lock.withLock {
            guard !isCancelled else { return false }
            isStarted = true
            task.resume()
            return true
        }
    }

    func cancel(_ task: URLSessionTask) {
        let shouldCancel = lock.withLock { () -> Bool in
            isCancelled = true
            return isStarted
        }
        if shouldCancel { task.cancel() }
    }
}
