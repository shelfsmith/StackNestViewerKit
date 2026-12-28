import Foundation

/// 開き直しの頼みの失敗。`StackNestViewerError` と同じく「コードを持つ構造体」なので、コードが増えても、
/// `switch error.code { … default: … }` で受けるホストのコンパイルは壊れない。券は決して入らない。
///
/// A failed reopen request. Like `StackNestViewerError` it is a struct carrying a code, so adding codes later doesn't
/// break hosts that `switch error.code { … default: … }`. It never contains the ticket.
public struct StackNestReopenError: Error, Sendable, Hashable, LocalizedError {
    /// 失敗の種類。 / The kind of failure.
    public struct Code: RawRepresentable, Sendable, Hashable {
        /// コードを表す文字列。 / The string that names the code.
        public let rawValue: String

        /// 文字列からコードを作る（表に無いコードの文言は `handoffFailed` と同じ）。
        ///
        /// Creates a code from a string (a code missing from the table gets the message of `handoffFailed`).
        public init(rawValue: String) { self.rawValue = rawValue }

        /// 券が使えない（無効にされた・壊れている）。 / The ticket is no longer valid, or damaged.
        public static let invalidTicket = Code(rawValue: "invalidTicket")
        /// StackNest の設定で開き直しが許可されていない。 / Reopening is turned off in StackNest's settings.
        public static let disabled = Code(rawValue: "disabled")
        /// 短い間に頼みすぎた。 / Too many requests in a short time.
        public static let tooManyRequests = Code(rawValue: "tooManyRequests")
        /// 本のライブラリが StackNest で開かれていない。 / The book's library isn't open in StackNest.
        public static let libraryNotOpen = Code(rawValue: "libraryNotOpen")
        /// 本のライブラリがロックされている。 / The book's library is locked.
        public static let libraryLocked = Code(rawValue: "libraryLocked")
        /// 本が無い。 / The book is gone.
        public static let bookNotFound = Code(rawValue: "bookNotFound")
        /// その本を開くビューアが、StackNest で別のアプリに変わった。 / StackNest now opens the book in another viewer.
        public static let viewerChanged = Code(rawValue: "viewerChanged")
        /// 渡し直しに失敗した。知らない応答もこれになる。 / The handoff failed; unknown responses are reported as this too.
        public static let handoffFailed = Code(rawValue: "handoffFailed")
        /// StackNest が見つからない。 / StackNest isn't installed.
        public static let notInstalled = Code(rawValue: "notInstalled")
        /// StackNest に届かない・答えが無い。StackNest のポートが変わった古い券もこれになる。頼みが届いていて、後から本が
        /// 渡されることもある。
        ///
        /// StackNest couldn't be reached or didn't answer, which includes tickets from before its port changed. The
        /// request may still have arrived, so the book can be handed over later.
        public static let unreachable = Code(rawValue: "unreachable")
        /// StackNest の起動の途中が、上限の時間までに終わらなかった。 / StackNest was still starting when time ran out.
        public static let startupTimedOut = Code(rawValue: "startupTimedOut")
        /// 開き直しの頼みが通じない応答。開き直しを知らない古い StackNest か、StackNest のポートが変わった後に、前の
        /// ポートで待ち受けている別のサーバ。
        ///
        /// The answer didn't come from a StackNest that supports reopening: either an older StackNest, or another server
        /// listening on StackNest's previous port after the port changed.
        public static let unsupported = Code(rawValue: "unsupported")
    }

    /// 失敗の種類。 / The kind of failure.
    public let code: Code

    /// もう一度頼むまで待つ時間。`tooManyRequests` で StackNest が知らせてきたときだけ付く。
    /// `==` はこの時間も比べるので、種類だけを見るときは `code` を比べる。
    ///
    /// How long to wait before asking again. Set only for `tooManyRequests`, when StackNest gives the time.
    /// `==` compares this too, so compare `code` to check only the kind of failure.
    public let retryAfter: Duration?

    /// 失敗を作る。 / Creates a failure.
    public init(_ code: Code, retryAfter: Duration? = nil) {
        self.code = code
        self.retryAfter = retryAfter
    }

    /// 既定の文言。`appName` を省くと `Bundle.main` の `CFBundleDisplayName` → `CFBundleName` → プロセス名。
    ///
    /// The default message. Without `appName`, uses `CFBundleDisplayName`, then `CFBundleName`, then the process name.
    public func message(language: StackNestLanguage = .preferred, appName: String? = nil) -> String {
        StackNestReopenMessages.template(for: code, language: language)
            .replacingOccurrences(of: "%@", with: appName ?? StackNestMessages.defaultAppName())
    }

    /// `message()` と同じ（既定の言語・アプリの名前）。
    ///
    /// The same as `message()` (default language and app name).
    public var errorDescription: String? { message() }
}

/// 開き直しの失敗の文の表（英日）。`%@` はアプリの名前。
enum StackNestReopenMessages {
    typealias Entry = (english: String, japanese: String)

    private static let handoffFailed: Entry = (
        english: "StackNest couldn't open this book again. Open it from StackNest.",
        japanese: "StackNest がこの本を開き直せませんでした。StackNest から開いてください。")

    static let table: [StackNestReopenError.Code: Entry] = [
        .invalidTicket: (
            english: "The ticket for reopening this book no longer works. Open this book from StackNest once.",
            japanese: "この本を開き直すための券が使えなくなりました。StackNest からこの本を一度開き直してください。"),
        .disabled: (
            english: "Reopening is turned off. Allow external viewers to reopen books in StackNest's settings, then try again.",
            japanese: "開き直しが許可されていません。StackNest の設定で外部ビューアからの開き直しを許可してから、もう一度お試しください。"),
        .tooManyRequests: (
            english: "StackNest received too many requests to reopen books. Wait a while, then try again.",
            japanese: "開き直しの回数が多すぎます。しばらくしてからもう一度お試しください。"),
        .libraryNotOpen: (
            english: "This book's library isn't open in StackNest. Open the library in StackNest, then try again.",
            japanese: "この本のライブラリが StackNest で開かれていません。StackNest でライブラリを開いてから、もう一度お試しください。"),
        .libraryLocked: (
            english: "This book's library is locked. Unlock it in StackNest, then try again.",
            japanese: "この本のライブラリはロックされています。StackNest で解錠してから、もう一度お試しください。"),
        .bookNotFound: (
            english: "This book is no longer in StackNest. Check your library in StackNest.",
            japanese: "この本は StackNest にありません。StackNest で本を確かめてください。"),
        .viewerChanged: (
            english: "StackNest no longer uses %@ to open this book. Open it from StackNest.",
            japanese: "StackNest でこの本を開くビューアが、%@ ではなくなっています。StackNest から開いてください。"),
        .handoffFailed: handoffFailed,
        .notInstalled: (
            english: "StackNest wasn't found on this Mac. Install StackNest, then try again.",
            japanese: "この Mac に StackNest が見つかりません。StackNest をインストールしてから、もう一度お試しください。"),
        .unreachable: (
            english: "Couldn't connect to StackNest. Open this book from StackNest once.",
            japanese: "StackNest に接続できませんでした。StackNest からこの本を一度開き直してください。"),
        .startupTimedOut: (
            english: "StackNest is taking a long time to start. Try again.",
            japanese: "StackNest の起動に時間がかかっています。もう一度お試しください。"),
        .unsupported: (
            english: "%@ couldn't ask StackNest to reopen this book. Open this book from StackNest once. If this keeps happening, update StackNest.",
            japanese: "%@ から StackNest に開き直しを頼めませんでした。StackNest からこの本を一度開き直してください。何度も起きるときは、StackNest を更新してください。"),
    ]

    /// コードの文言。表に無いコードは `handoffFailed` と同じ。
    static func template(for code: StackNestReopenError.Code, language: StackNestLanguage) -> String {
        let entry = table[code] ?? handoffFailed
        switch language {
        case .english: return entry.english
        case .japanese: return entry.japanese
        }
    }
}
