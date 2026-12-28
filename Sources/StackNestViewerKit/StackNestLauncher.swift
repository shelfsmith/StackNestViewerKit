import AppKit
import StackNestViewerKitCore

/// StackNest が動いているかの確かめと、起動の処理。`StackNestReopener` が、接続できないときにだけ使う。
/// 試験では `init(isRunning:launch:)` で差し替え、実物の StackNest を起動しない。
///
/// Checks whether StackNest is running and launches it. `StackNestReopener` uses it only when it can't connect.
/// In tests, replace it with `init(isRunning:launch:)` so that the real StackNest isn't launched.
public struct StackNestLauncher: Sendable {
    /// 起動するアプリの bundle id。参照ファイルや券からは受け取らない（どのアプリを起動するかを外から選ばせない）。
    static let bundleIdentifier = "app.shelfsmith.stacknest"

    let isRunning: @Sendable () async -> Bool
    let launch: @Sendable () async throws -> Void

    /// 確かめと起動の処理を差し替える。`launch` が `StackNestReopenError` を投げると、そのまま `reopen` の失敗になる
    /// （`CancellationError` もそのまま。ほかのエラーは `.unreachable`）。`reopen` は `launch` が戻るのを待たずに送り直しを
    /// 続ける。`launch` の Task は、`reopen` が抜けるときに取り消される。
    /// ただし、StackNest が起動の途中だと答えた後は、動いていると分かるので、`launch` の失敗を投げずに待つ。
    /// `isRunning` は接続を拒まれるたびに呼ばれる（起動を始めた後と、StackNest が起動の途中だと答えた後は呼ばれない）。
    /// すぐ戻ること。戻るまでは取り消しも上限も効かないので、起動の完了などの待ちには使わない。
    ///
    /// Supplies custom check and launch steps. A `StackNestReopenError` thrown by `launch` becomes the failure of
    /// `reopen` as is (so does `CancellationError`; any other error becomes `.unreachable`). `reopen` keeps resending
    /// without waiting for `launch` to return, and cancels the task running `launch` when it finishes.
    /// Once StackNest has answered that it is starting, though, it is known to be running, so `reopen` keeps waiting
    /// instead of throwing a failure from `launch`.
    /// `isRunning` is called each time the connection is refused, until a launch starts or StackNest answers that it is
    /// starting. It must return promptly: cancellation and the limits don't apply until it does, so don't use it to
    /// wait for anything, such as the end of a launch.
    public init(isRunning: @escaping @Sendable () async -> Bool, launch: @escaping @Sendable () async throws -> Void) {
        self.isRunning = isRunning
        self.launch = launch
    }

    /// この Mac に入っている StackNest を、前面に出さずに起動する。見つからなければ `.notInstalled`。
    ///
    /// Launches the StackNest installed on this Mac without bringing it to the front. Fails with `.notInstalled` when
    /// it can't be found.
    public static let system = StackNestLauncher(
        isRunning: {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).contains { !$0.isTerminated }
        },
        launch: {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
                throw StackNestReopenError(.notInstalled)
            }
            try await open(url)
        })

    /// 場所を決めた StackNest を、前面に出さずに起動する（開発中の版を試すときなど）。その場所に StackNest
    /// （bundle id が `app.shelfsmith.stacknest` のアプリ）が無ければ、何も起動せずに `.notInstalled`。動いているかも、その
    /// 場所のアプリだけを見る。`url` には、利用者やほかのアプリから渡された値を使わない。
    ///
    /// Launches the StackNest at a given location without bringing it to the front, for trying a development build for
    /// example. Fails with `.notInstalled`, launching nothing, unless StackNest (an app whose bundle ID is
    /// `app.shelfsmith.stacknest`) is there. Only the app at that location counts as running. Don't pass a `url` that
    /// came from the user or another app.
    public static func application(at url: URL) -> StackNestLauncher {
        StackNestLauncher(
            isRunning: {
                let location = url.resolvingSymlinksInPath().path
                return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).contains {
                    !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == location
                }
            },
            launch: {
                // どのアプリを起動するかを、渡された場所だけで決めさせない。
                guard Bundle(url: url)?.bundleIdentifier == bundleIdentifier else { throw StackNestReopenError(.notInstalled) }
                try await open(url)
            })
    }

    /// 起動の完了まで待つ。async の版は `Sendable` でない値を返すので、完了ハンドラの版を使う。
    private static func open(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}
