import Foundation
import StackNestViewerKitTesting
import Testing

@testable import StackNestViewerKit

/// 開き直しの頼み: 要求の形・応答の振り分け・起動と送り直し・上限・取り消し。
/// どの試験も起動の処理を差し替え（ふだん使っている StackNest を起動しない）、待ちは偽の時計で進める。
@Suite("開き直しの頼み")
struct StackNestReopenerTests {
    // MARK: - 要求と応答

    @Test("券を見出しに入れて 1 回だけ POST する")
    func sendsOnePostWithTicketInHeader() async throws {
        let bench = Bench([.json(200, #"{"result":"handedOver"}"#)])
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.stub.reopenRequests.count == 1)
        let request = try #require(bench.stub.reopenRequests.first)
        #expect(request.method == "POST")
        #expect(request.path == "/api/v1/viewer/reopen")
        #expect(request.query == nil)
        #expect(request.matchesTicket)
        #expect(request.contentType == "application/json")
        #expect(request.body == Data(#"{"version":1}"#.utf8))
        #expect(request.viewerHeader == expectedViewerHeader)
        #expect(bench.stub.requests.isEmpty, "本の API の記録には混ざらない")
        #expect(bench.clock.sleeps.isEmpty)
    }

    @Test("名乗りを渡しても format= は部品が読める最新の版になる")
    func identificationUsesNewestFormat() async throws {
        let bench = Bench([], adjust: {
            $0.identification = StackNestViewerIdentification(
                bundleIdentifier: "com.example.viewer", version: "2.0", format: 99)
        })
        _ = try await bench.reopen()
        let sent = StackNestViewerIdentification.parse(bench.stub.reopenRequests.first?.viewerHeader)
        #expect(sent?.bundleIdentifier == "com.example.viewer")
        #expect(sent?.version == "2.0")
        #expect(sent?.format == StackNestFormat.supportedVersions.max())
    }

    @Test("用意に時間がかかる本は preparing")
    func reportsPreparing() async throws {
        #expect(try await Bench([.json(202, #"{"result":"preparing"}"#)]).reopen() == .preparing)
    }

    @Test("結果は状態コードではなく本文で決まる")
    func bodyDecidesTheOutcome() async throws {
        #expect(try await Bench([.json(200, #"{"result":"preparing"}"#)]).reopen() == .preparing)
        #expect(try await Bench([.json(202, #"{"result":"handedOver"}"#)]).reopen() == .handedOver)
    }

    @Test("断りの符号は同じ名前のコードになり、送り直さない", arguments: [
        (401, "invalidTicket", StackNestReopenError.Code.invalidTicket), (403, "disabled", .disabled),
        (429, "tooManyRequests", .tooManyRequests), (409, "libraryNotOpen", .libraryNotOpen),
        (409, "libraryLocked", .libraryLocked), (409, "viewerChanged", .viewerChanged),
        (404, "bookNotFound", .bookNotFound), (500, "handoffFailed", .handoffFailed),
    ])
    func mapsReasons(status: Int, reason: String, code: StackNestReopenError.Code) async {
        #expect(code.rawValue == reason)
        await Bench([.json(status, #"{"reason":"\#(reason)"}"#)]).expectFailure(code, requests: 1)
    }

    @Test("知らない符号・部品の側だけの符号・503 でない starting は handoffFailed", arguments: [
        (409, "futureReason"), (404, "futureReason"), (409, "notInstalled"), (500, "unreachable"), (409, "starting"),
    ])
    func unknownReasonIsHandoffFailed(status: Int, reason: String) async {
        await Bench([.json(status, #"{"reason":"\#(reason)"}"#)]).expectFailure(.handoffFailed, requests: 1)
    }

    @Test("符号の無い 401・404 は、unsupported（古い StackNest か、別のサーバ）", arguments: [401, 404], ["", "Not Found", "{}"])
    func missingReasonMeansUnsupported(status: Int, body: String) async {
        await Bench([.json(status, body)]).expectFailure(.unsupported, requests: 1)
    }

    @Test("別のサーバの応答を成功と言わない")
    func foreignServerIsNotSuccess() async {
        await Bench([.json(200, "hello")]).expectFailure(.handoffFailed, requests: 1)
        await Bench([.json(200, #"{"result":"other"}"#)]).expectFailure(.handoffFailed, requests: 1)
        let bench = Bench([])
        // 転送の応答そのもので終わる（付いて行ったり送り直したりすれば、この失敗にならない）。
        bench.stub.onReopen([.redirect(to: URL(string: "http://127.0.0.1:51234/api/v1/viewer/reopen")!),
                             .json(200, #"{"result":"handedOver"}"#)])
        await bench.expectFailure(.handoffFailed, requests: 1)
    }

    @Test("決まりに無い応答は handoffFailed で、送り直さない",
          arguments: [400, 403, 413, 415, 500, 502, 503, 201, 204, 301, 307])
    func otherResponsesAreHandoffFailed(status: Int) async {
        await Bench([.status(status)]).expectFailure(.handoffFailed, requests: 1)
        if (200..<400).contains(status) {
            await Bench([.json(status, #"{"result":"handedOver"}"#)]).expectFailure(.handoffFailed, requests: 1)
        }
    }

    @Test("本文は 64 KiB まで。超えたら中身を読まない（401・404 は別のサーバとみなす）", arguments: [200, 401, 404, 503])
    func oversizedBodyIsNotRead(status: Int) async throws {
        let core = status == 200 ? #"{"result":"handedOver"}"# : #"{"reason":"starting"}"#
        let body = core + String(repeating: " ", count: 65_537 - core.utf8.count)
        await Bench([.json(status, body)])
            .expectFailure(status == 401 || status == 404 ? .unsupported : .handoffFailed, requests: 1)
        if status == 200 {
            #expect(try await Bench([.json(status, String(body.dropLast()))]).reopen() == .handedOver, "ちょうどは読む")
        }
    }

    // MARK: - 起動と送り直し

    @Test("動いていなければ 1 回だけ起動し、0.5 秒ごとに送り直す")
    func launchesOnceWhenNotRunning() async throws {
        let bench = Bench([.refused, .refused, .refused, .json(200, #"{"result":"handedOver"}"#)], isRunning: false)
        #expect(try await bench.reopen() == .handedOver)
        #expect(await waitUntil { bench.launcher.launches == 1 })
        #expect(bench.launcher.checks == 1)
        #expect(bench.clock.sleeps == Array(repeating: .milliseconds(500), count: 3))
        #expect(bench.stub.reopenRequests.count == 4)
    }

    @Test("動いているなら起動せず、5 秒まで待つ")
    func waitsWithoutLaunchingWhenRunning() async {
        let bench = Bench([.refused], isRunning: true)
        await bench.expectFailure(.unreachable, requests: 11)
        #expect(bench.launcher.launches == 0)
        #expect(bench.clock.total == .seconds(5))
    }

    @Test("終了の途中の StackNest に当たっても、終了を待って 1 回だけ起動する")
    func launchesOnceTheTerminatingAppIsGone() async throws {
        let checks = Counter()
        let launches = Counter()
        let clock = FakeClock()
        let bench = Bench(Array(repeating: .refused, count: 14) + [.json(200, #"{"result":"handedOver"}"#)],
                          isRunning: true, clock: clock, adjust: {
            $0.launcher = StackNestLauncher(
                isRunning: {
                    checks.increment()
                    return checks.value < 3
                },
                launch: { launches.increment() })
            $0.sleep = { duration in
                clock.sleep(duration)
                if checks.value >= 3 { _ = await waitUntil { launches.value > 0 } }
            }
        })
        #expect(try await bench.reopen() == .handedOver, "起動した後は 5 秒で諦めない")
        #expect(checks.value == 3)
        #expect(launches.value == 1)
    }

    // MARK: - 接続を拒まれたことが「接続が切れた」で届く macOS（27.3 で確認）

    @Test("接続が切れたと言われても、ポートが拒んでいれば起動して送り直す")
    func lostConnectionToAClosedPortLaunches() async throws {
        let bench = Bench([.failure(.networkConnectionLost), .refused, .failure(.networkConnectionLost),
                           .json(200, #"{"result":"handedOver"}"#)], isRunning: false,
                          adjust: { $0.refusesConnections = { _ in true } })
        #expect(try await bench.reopen() == .handedOver)
        #expect(await waitUntil { bench.launcher.launches == 1 })
        #expect(bench.stub.reopenRequests.count == 4)
    }

    @Test("確かめるのは券のポート")
    func checksThePortOfTheTicket() async throws {
        let ports = Ports()
        let bench = Bench([.failure(.networkConnectionLost)], isRunning: true,
                          adjust: { $0.refusesConnections = { ports.add($0); return false } })
        await bench.expectFailure(.unreachable, requests: 1)
        #expect(ports.values == [bench.stub.bookURL.port])
    }

    @Test("起動した後に接続が切れたら、口が立つ途中とみなして送り直す（ポートは見ない）")
    func lostConnectionAfterLaunchingIsRetried() async throws {
        let bench = Bench([.refused, .failure(.networkConnectionLost), .json(200, #"{"result":"handedOver"}"#)],
                          isRunning: false, adjust: { $0.refusesConnections = { _ in false } })
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.stub.reopenRequests.count == 3)
    }

    @Test("StackNest が動いていると分かった後は、一度拒まれていてもポートを見て、待ち受けがあれば送り直さない")
    func lostConnectionToARunningStackNestIsNotResent() async {
        let running = Bench([.refused, .failure(.networkConnectionLost)], isRunning: true,
                            adjust: { $0.refusesConnections = { _ in false } })
        await running.expectFailure(.unreachable, requests: 2)
        #expect(running.launcher.launches == 0)

        let starting = Bench([.refused, .json(503, #"{"reason":"starting"}"#), .failure(.networkConnectionLost)],
                             isRunning: false, adjust: { $0.refusesConnections = { _ in false } })
        await starting.expectFailure(.unreachable, requests: 3)
    }

    @Test("ポートを確かめている間に取り消すと、CancellationError で終わる")
    func cancellingDuringThePortCheck() async {
        let ports = Ports()
        let bench = Bench([.failure(.networkConnectionLost)], isRunning: true, adjust: {
            $0.refusesConnections = { port in
                ports.add(port)
                try? await Task.sleep(for: .seconds(30))
                return false
            }
        })
        let task = Task { try await bench.reopen() }
        #expect(await waitUntil { !ports.values.isEmpty })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("接続が切れ続けても、上限で諦める")
    func lostConnectionsStopAtTheLimit() async {
        let bench = Bench([.failure(.networkConnectionLost)], isRunning: true,
                          adjust: { $0.refusesConnections = { _ in true } })
        await bench.expectFailure(.unreachable, requests: 11)
        #expect(bench.launcher.launches == 0)
        #expect(bench.clock.total == .seconds(5))
    }

    @Test("ポートの確かめ: 待ち受けている間は拒まれず、閉じた後は拒まれる")
    func loopbackPortCheck() async throws {
        let listener = try LoopbackListener()
        #expect(await LoopbackPort.refusesConnections(listener.port) == false)
        listener.stop()
        #expect(await LoopbackPort.refusesConnections(listener.port))
        #expect(await LoopbackPort.refusesConnections(0) == false)
        #expect(await LoopbackPort.refusesConnections(70_000) == false)
    }

    @Test("起動しても接続できなければ 30 秒で諦める")
    func givesUpAfterLaunchLimit() async {
        let bench = Bench([.refused], isRunning: false)
        await bench.expectFailure(.unreachable, requests: 61)
        #expect(await waitUntil { bench.launcher.launches == 1 })
        #expect(bench.clock.total == .seconds(30))
    }

    @Test("起動の途中は Retry-After のとおりに待つ")
    func honorsRetryAfterWhileStarting() async throws {
        let bench = Bench([.starting("1"), .starting("1"), .json(200, #"{"result":"handedOver"}"#)], isRunning: false)
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.clock.sleeps == [.seconds(1), .seconds(1)])
        #expect(bench.launcher.launches == 0)
    }

    @Test("動いていても起動の途中なら、5 秒で諦めない（接続不可の後でも）", arguments: [false, true])
    func extendsLimitWhenRunningButStarting(refusedFirst: Bool) async throws {
        let bench = Bench((refusedFirst ? [.refused] : []) + Array(repeating: .starting("1"), count: 10)
                          + [.json(200, #"{"result":"handedOver"}"#)], isRunning: true)
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.clock.total >= .seconds(10))
    }

    @Test("上限には要求にかかった時間も数える")
    func limitCountsRequestTime() async {
        // 2 秒で断られるので、0・2.5・5 秒に送り、7 秒で諦める。
        let bench = Bench([.refused], isRunning: true, secondsPerRequest: 2)
        await bench.expectFailure(.unreachable, requests: 3)
        #expect(bench.clock.sleeps == [.milliseconds(500), .milliseconds(500)])
    }

    @Test("起動の処理が戻らなくても、30 秒で諦める。後から戻っても何も送らない")
    func hangingLaunchStillGivesUp() async {
        let hang = HangingLaunch()
        let bench = Bench([.refused], isRunning: false, onLaunch: { await hang.run() })
        await bench.expectFailure(.unreachable, requests: 61)
        #expect(bench.clock.total == .seconds(30))
        #expect(await waitUntil { hang.isWaiting })
        hang.release()
        #expect(await waitUntil { bench.launcher.finished == 1 })
        #expect(bench.launcher.launches == 1)
        #expect(bench.stub.reopenRequests.count == 61)
    }

    @Test("起動の処理が戻らなくても、口が立てば渡し直せる")
    func hangingLaunchDoesNotBlockSuccess() async throws {
        let hang = HangingLaunch()
        let bench = Bench([.refused, .refused, .json(200, #"{"result":"handedOver"}"#)], isRunning: false,
                          onLaunch: { await hang.run() })
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.stub.reopenRequests.count == 3)
        #expect(await waitUntil { hang.isWaiting })
        #expect(bench.launcher.finished == 0)
        hang.release()
    }

    @Test("起動に失敗しても、StackNest が起動の途中だと答えたら待つ")
    func startingReplyOutweighsLaunchFailure() async throws {
        let hang = HangingLaunch()
        let failed = Counter()
        let bench = Bench([.refused, .starting("1"), .json(200, #"{"result":"handedOver"}"#)], isRunning: false, onLaunch: {
            await hang.run()
            failed.increment()
            throw CocoaError(.fileNoSuchFile)
        }, adjust: {
            // 起動の失敗は、起動の途中だという答えの後の待ちの間に起こす。投げる所まで来たのを待ち、
            // 記録される分の時間も置いてから抜ける。
            $0.sleep = { duration in
                guard duration == .seconds(1) else { return }
                _ = await waitUntil { hang.isWaiting }
                hang.release()
                _ = await waitUntil { failed.value == 1 }
                try await Task.sleep(for: .milliseconds(20))
            }
        })
        #expect(try await bench.reopen() == .handedOver)
        #expect(failed.value == 1)
    }

    @Test("起動の途中が終わらなければ 30 秒で startupTimedOut")
    func startupThatNeverEndsTimesOut() async {
        let bench = Bench([.starting("1")], isRunning: true)
        await bench.expectFailure(.startupTimedOut, requests: 31)
        #expect(bench.clock.total == .seconds(30))
    }

    @Test("起動の途中の後に接続できなくなっても、起動しない")
    func refusedAfterStartingDoesNotLaunch() async throws {
        let bench = Bench([.starting("1"), .refused, .refused, .json(200, #"{"result":"handedOver"}"#)], isRunning: false)
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.launcher.launches == 0)
        #expect(bench.launcher.checks == 0)
    }

    @Test("Retry-After は 1〜5 秒に収める（読めなければ 1 秒）", arguments: [
        (nil, 1), ("abc", 1), ("0", 1), ("-1", 1), ("Sun, 27 Dec 2026 00:00:00 GMT", 1), ("3", 3), ("3600", 5),
        ("99999999999999999999999", 5),
    ] as [(String?, Int)])
    func clampsRetryAfter(header: String?, seconds: Int) async throws {
        let bench = Bench([.starting(header), .json(200, #"{"result":"handedOver"}"#)])
        #expect(try await bench.reopen() == .handedOver)
        #expect(bench.clock.sleeps == [.seconds(seconds)])
    }

    @Test("頼みすぎの失敗には、待つ時間が付く（読めなければ nil。長すぎる値は 1 時間まで）", arguments: [
        ("12", 12), ("60", 60), ("0", 1), ("99999999999999999999999", 3600), (nil, nil), ("abc", nil), ("-1", nil),
    ] as [(String?, Int?)])
    func tooManyRequestsCarriesTheWait(header: String?, seconds: Int?) async {
        let bench = Bench([.status(429, headers: header.map { ["Retry-After": $0] } ?? [:],
                                   body: Data(#"{"reason":"tooManyRequests"}"#.utf8))])
        let error = await #expect(throws: StackNestReopenError.self) { try await bench.reopen() }
        #expect(error?.code == .tooManyRequests)
        #expect(error?.retryAfter == seconds.map { .seconds($0) })
        #expect(bench.clock.sleeps.isEmpty)
    }

    @Test("ほかの失敗には、待つ時間が付かない")
    func otherFailuresCarryNoWait() async {
        let bench = Bench([.status(409, headers: ["Retry-After": "5"], body: Data(#"{"reason":"libraryLocked"}"#.utf8))])
        await #expect(throws: StackNestReopenError(.libraryLocked)) { try await bench.reopen() }
    }

    @Test("待ちは残り時間を超えない")
    func waitNeverExceedsRemainingTime() async {
        let bench = Bench([.starting("5")], adjust: { $0.launchLimit = .seconds(12) })
        await bench.expectFailure(.startupTimedOut, requests: 4)
        #expect(bench.clock.sleeps == [.seconds(5), .seconds(5), .seconds(2)])
    }

    @Test("起動の失敗は、上限を待たずに返る（アプリが無ければ notInstalled、ほかは unreachable）", arguments: [
        (StackNestReopenError(.notInstalled) as any Error, StackNestReopenError.Code.notInstalled),
        (CocoaError(.fileNoSuchFile) as any Error, .unreachable),
    ])
    func launchFailureIsReported(thrown: any Error, code: StackNestReopenError.Code) async {
        let bench = Bench([.refused], isRunning: false, onLaunch: { throw thrown }, adjust: shortRealWaits)
        let start = ContinuousClock.now
        await #expect(throws: StackNestReopenError(code)) { try await bench.reopen() }
        // `.unreachable` は 30 秒の上限でも返るので、上限より前に返ったことも見る。
        #expect(start.duration(to: .now) < .seconds(15))
        #expect(bench.launcher.launches == 1)
    }

    @Test("起動の処理が投げた CancellationError は、そのまま返る")
    func launchCancellationIsPassedThrough() async {
        let bench = Bench([.refused], isRunning: false, onLaunch: { throw CancellationError() }, adjust: shortRealWaits)
        await #expect(throws: CancellationError.self) { try await bench.reopen() }
    }

    /// 起動は並行に走るので、その失敗が届くまでの実時間を少し与える。失敗が返らなければ、
    /// 実時間の上限で `.unreachable` になる。
    private func shortRealWaits(_ configuration: inout StackNestReopener.Configuration) {
        configuration.sleep = { _ in try await Task.sleep(for: .milliseconds(5)) }
        configuration.now = { ContinuousClock.now }
    }

    /// 正しい id の偽のアプリでは試さない（同じ id の本物が起動しうる）。
    @Test("場所を決めた起動は、そこに StackNest が無ければ何も起動せず notInstalled",
          arguments: ["otherIdentifier", "noInfoPlist", "missing"])
    func applicationAtRefusesOtherApps(variant: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kit-launcher-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appendingPathComponent("Fake.app")
        if variant != "missing" {
            let contents = app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            if variant == "otherIdentifier" {
                let info = ["CFBundleIdentifier": "com.example.other", "CFBundlePackageType": "APPL"]
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
                #expect(Bundle(url: app)?.bundleIdentifier == "com.example.other")
            }
        }
        let launcher = StackNestLauncher.application(at: app)
        #expect(await !launcher.isRunning())
        await #expect(throws: StackNestReopenError(.notInstalled)) { try await launcher.launch() }
    }

    @Test("届いたかもしれない失敗は送り直さない（頼みを二重にしない）",
          arguments: [URLError.Code.timedOut, .networkConnectionLost, .cannotFindHost])
    func requestTimeoutIsNotResent(code: URLError.Code) async {
        let bench = Bench([.failure(code)], isRunning: false)
        await bench.expectFailure(.unreachable, requests: 1)
        #expect(bench.launcher.launches == 0)
    }

    @Test("呼び出しが取り消されていないのに通信の側が返した取り消しは、unreachable にする（送り直さない）")
    func transportCancellationIsUnreachable() async {
        let bench = Bench([.failure(.cancelled)], isRunning: false)
        await bench.expectFailure(.unreachable, requests: 1)
        #expect(bench.launcher.launches == 0)
    }

    // MARK: - 取り消し

    @Test("待ちの途中の取り消しで止まり、その後は送らない")
    func cancellationStopsRetries() async throws {
        let sleeping = Counter()
        let bench = Bench([.refused], adjust: {
            $0.sleep = { _ in
                sleeping.increment()
                try await Task.sleep(for: .seconds(60))
            }
        })
        let task = Task { try await bench.reopen() }
        #expect(await waitUntil { sleeping.value == 1 })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(bench.stub.reopenRequests.count == 1)
    }

    @Test("起動の処理が戻らない間も、取り消せばすぐ戻り、その後は送らない")
    func cancellationDoesNotWaitForTheLaunch() async throws {
        let hang = HangingLaunch()
        let sleeping = Counter()
        let bench = Bench([.refused], isRunning: false, onLaunch: { await hang.run() }, adjust: {
            $0.sleep = { _ in
                sleeping.increment()
                try await Task.sleep(for: .seconds(60))
            }
        })
        let task = Task { try await bench.reopen() }
        #expect(await waitUntil { hang.isWaiting && sleeping.value == 1 })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(bench.launcher.finished == 0, "起動が戻る前に抜けている")
        hang.release()
        #expect(await waitUntil { bench.launcher.finished == 1 })
        #expect(bench.stub.reopenRequests.count == 1)
    }

    @Test("待ちが取り消しを投げなくても、次の要求は出さない")
    func cancellationIsCheckedAfterTheWait() async throws {
        let bench = Bench([.refused], adjust: { $0.sleep = { _ in withUnsafeCurrentTask { $0?.cancel() } } })
        let task = Task { try await bench.reopen() }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(bench.stub.reopenRequests.count == 1)
    }

    @Test("始める前に取り消されていれば、要求を出さない")
    func cancelledBeforeStartSendsNothing() async throws {
        let bench = Bench([])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await bench.reopen()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(bench.stub.reopenRequests.isEmpty)
    }

    @Test("応答を待つ間の取り消しは、要求を止めてすぐ戻る")
    func cancellationStopsTheRequestInFlight() async throws {
        let bench = Bench([], adjust: {
            $0.makeURLSessionConfiguration = {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.protocolClasses = [SilentProtocol.self]
                return configuration
            }
        })
        let task = Task { try await bench.reopen() }
        #expect(await waitUntil { SilentProtocol.started.value == 1 })
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await waitUntil { SilentProtocol.stopped.value == 1 })
    }

    // MARK: - 設定・見立て・文言

    @Test("URLSession は保管とプロキシを持たない")
    func sessionIsHardened() {
        let configuration = Bench([]).reopener.urlSessionConfigurationForTesting
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.connectionProxyDictionary?.isEmpty == true)
    }

    @Test("見立ては、知らない券と違うポートには接続不可で答える")
    func stubRefusesUnknownTicketsAndPorts() async throws {
        let bench = Bench([])
        for ticket in [StackNestReopenTicket(token: "unknown.ticket", port: 51234),
                       StackNestReopenTicket(token: bench.stub.reopenTicketToken, port: 51235)] {
            await #expect(throws: StackNestReopenError(.unreachable)) {
                try await bench.reopener.reopen(try #require(ticket))
            }
        }
        #expect(bench.stub.reopenRequests.isEmpty)
    }

    @Test("見立ての券は見立てごとに違い、頼みは混ざらない")
    func stubsDoNotMix() async throws {
        let first = Bench([.json(202, #"{"result":"preparing"}"#)])
        let second = Bench([])
        #expect(first.stub.reopenTicketToken != second.stub.reopenTicketToken)
        #expect(try await first.reopen() == .preparing)
        #expect(try await second.reopen() == .handedOver)
        #expect(first.stub.reopenRequests.count == 1 && second.stub.reopenRequests.count == 1)
    }

    static let allCodes: [StackNestReopenError.Code] = [
        .invalidTicket, .disabled, .tooManyRequests, .libraryNotOpen, .libraryLocked, .bookNotFound, .viewerChanged,
        .handoffFailed, .notInstalled, .unreachable, .startupTimedOut, .unsupported,
    ]

    @Test("すべてのコードに英日の文がある", arguments: allCodes)
    func messagesExistInBothLanguages(code: StackNestReopenError.Code) throws {
        let entry = try #require(StackNestReopenMessages.table[code])
        #expect(!entry.english.isEmpty && !entry.japanese.isEmpty)
        #expect(entry.english.contains("%@") == entry.japanese.contains("%@"))
        #expect(!entry.english.contains("\u{2019}"))
        let error = StackNestReopenError(code)
        let english = error.message(language: .english, appName: "Example Viewer")
        let japanese = error.message(language: .japanese, appName: "Example Viewer")
        #expect(english != japanese)
        #expect(!(english + japanese).contains("%"))
        #expect(error.errorDescription == error.message())
        // 利用者が次にすることが文に入っている。
        let nextSteps: [StackNestReopenError.Code: String] = [
            .unreachable: "StackNest からこの本を一度開き直してください",
            .invalidTicket: "StackNest からこの本を一度開き直してください",
            .libraryLocked: "StackNest で解錠",
            .libraryNotOpen: "StackNest でライブラリを開",
            .disabled: "StackNest の設定で外部ビューアからの開き直しを許可",
            .unsupported: "StackNest からこの本を一度開き直してください",
            .startupTimedOut: "StackNest の起動に時間がかかっています。もう一度お試しください",
        ]
        if let step = nextSteps[code] { #expect(japanese.contains(step)) }
        if code == .unsupported { #expect(english.contains("Open this book from StackNest once")) }
    }

    @Test("文の表に余りは無く、表に無いコードは handoffFailed の文になる")
    func messageTableIsComplete() {
        #expect(Set(StackNestReopenMessages.table.keys) == Set(Self.allCodes))
        #expect(StackNestReopenError(.init(rawValue: "somethingNew")).message(language: .japanese)
                == StackNestReopenError(.handoffFailed).message(language: .japanese))
    }

    @Test("失敗にも頼む役の説明にも、券は出ない")
    func ticketIsNeverPrinted() async throws {
        let bench = Bench([.json(401, #"{"reason":"invalidTicket"}"#)])
        let error = await #expect(throws: StackNestReopenError.self) { try await bench.reopen() }
        var printed = "\(bench.reopener)" + String(reflecting: bench.reopener) + "\(bench.stub.reopenRequests)"
        dump(error, to: &printed)
        dump(bench.reopener, to: &printed)
        dump(bench.stub.reopenRequests, to: &printed)
        printed += error?.message(language: .english) ?? ""
        printed += error?.message(language: .japanese) ?? ""
        #expect(!printed.contains(bench.stub.reopenTicketToken))
    }
}

// MARK: - 試験の道具

/// 見立て・偽の時計・偽の起動をつないだ 1 組。実物の StackNest にも実時間にも触れない。
private struct Bench: Sendable {
    let stub = StackNestStubServer()
    let clock: FakeClock
    let launcher: FakeLauncher
    let reopener: StackNestReopener

    init(_ responses: [StackNestStubServer.Response], isRunning: Bool = true, secondsPerRequest: Int = 0,
         clock: FakeClock = FakeClock(), onLaunch: @escaping @Sendable () async throws -> Void = {},
         adjust: (inout StackNestReopener.Configuration) -> Void = { _ in })
    {
        let launcher = FakeLauncher()
        self.clock = clock
        self.launcher = launcher
        stub.onReopen(responses)
        var configuration = stub.reopenConfiguration()
        configuration.launcher = StackNestLauncher(
            isRunning: {
                launcher.noteCheck()
                return isRunning
            },
            launch: {
                launcher.noteLaunch()
                defer { launcher.noteFinish() }
                try await onLaunch()
            })
        configuration.sleep = {
            clock.sleep($0)
            // 偽の時計はすぐ進むので、起動の Task が走り出す前に `reopen` が終わらないよう、始まるのを待つ。
            // 起動の開始を待つので、起動が走り出す前に抜ける順はどの試験でも起きない。
            if !isRunning, launcher.checks > 0 { _ = await waitUntil { launcher.launches > 0 } }
        }
        configuration.now = { [stub] in clock.now + .seconds(secondsPerRequest * stub.reopenRequests.count) }
        adjust(&configuration)
        reopener = StackNestReopener(configuration: configuration)
    }

    func reopen() async throws -> StackNestReopenOutcome {
        let reference = try stub.reference().with(reopenTicketToken: stub.reopenTicketToken)
        return try await reopener.reopen(try #require(reference.reopenTicket))
    }

    func expectFailure(_ code: StackNestReopenError.Code, requests: Int,
                       sourceLocation: SourceLocation = #_sourceLocation) async
    {
        await #expect(throws: StackNestReopenError(code), sourceLocation: sourceLocation) { try await reopen() }
        #expect(stub.reopenRequests.count == requests, sourceLocation: sourceLocation)
    }
}

/// 待つと、その分だけすぐ進む時計。
private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var elapsed = Duration.zero
    private var recorded: [Duration] = []

    var now: ContinuousClock.Instant { lock.withLock { start + elapsed } }
    var sleeps: [Duration] { lock.withLock { recorded } }
    var total: Duration { sleeps.reduce(.zero, +) }

    func sleep(_ duration: Duration) {
        lock.withLock {
            recorded.append(duration)
            elapsed += duration
        }
    }

    func advance(by duration: Duration) { lock.withLock { elapsed += duration } }
}

/// 起動の代わりに回数だけを数える。
private final class FakeLauncher: Sendable {
    private let checkCounter = Counter()
    private let launchCounter = Counter()
    private let finishCounter = Counter()

    var checks: Int { checkCounter.value }
    var launches: Int { launchCounter.value }
    /// 起動の処理が戻った（投げた）回数。
    var finished: Int { finishCounter.value }
    func noteFinish() { finishCounter.increment() }
    func noteCheck() { checkCounter.increment() }
    func noteLaunch() { launchCounter.increment() }
}

/// `release()` を呼ぶまで戻らない起動の処理（取り消しにも応じない）。
private final class HangingLaunch: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    var isWaiting: Bool { lock.withLock { continuation != nil } }

    func run() async {
        await withCheckedContinuation { waiting in lock.withLock { continuation = waiting } }
    }

    func release() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume()
    }
}

private final class Ports: @unchecked Sendable {
    private let lock = NSLock()
    private var ports: [Int] = []

    var values: [Int] { lock.withLock { ports } }
    func add(_ port: Int) { lock.withLock { ports.append(port) } }
}

/// 127.0.0.1 の空きポートで待ち受けるだけのソケット。
private final class LoopbackListener {
    let port: Int
    private let descriptor: Int32

    init() throws {
        descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let descriptor = descriptor
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1
            }
        }
        port = Int(UInt16(bigEndian: address.sin_port))
        guard result == 0, Darwin.listen(descriptor, 4) == 0 else {
            close(descriptor)
            throw POSIXError(.EADDRNOTAVAIL)
        }
    }

    /// 待ち受けをやめる。1 回だけ呼ぶ。
    func stop() { close(descriptor) }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

/// 要求を受けたまま答えない（使う試験は 1 つだけ。数は型で持つ）。
private final class SilentProtocol: URLProtocol, @unchecked Sendable {
    static let started = Counter()
    static let stopped = Counter()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.started.increment() }
    override func stopLoading() { Self.stopped.increment() }
}

private extension StackNestStubServer.Response {
    static var refused: Self { .failure(.cannotConnectToHost) }

    static func json(_ status: Int, _ body: String) -> Self {
        .status(status, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
    }

    static func starting(_ retryAfter: String?) -> Self {
        .status(503, headers: retryAfter.map { ["Retry-After": $0] } ?? [:], body: Data(#"{"reason":"starting"}"#.utf8))
    }
}
