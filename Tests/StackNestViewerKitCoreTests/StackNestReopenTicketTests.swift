import Foundation
import Testing

@testable import StackNestViewerKitCore

/// 開き直しの券。参照ファイルを往復すること、形の外れた券で参照ファイルを断らないこと、券が文字列に出ないことを固定する。
@Suite("開き直しの券")
struct StackNestReopenTicketTests {
    private static let localBook = "http://127.0.0.1:50123/api/v1/libraries/L/books/7"

    private func makeReference(book: String, handoff: StackNestHandoffGroup? = nil) throws -> StackNestBookReference {
        try StackNestBookReference(
            version: 1, title: "Example Book", bookURL: try #require(URL(string: book)), token: "read-token",
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000), pageCount: 180, direction: .rightToLeft,
            startPage: 41, handoff: handoff)
    }

    @Test("券は参照ファイルを往復し、ポートは book から決まる（ファイルには文字列だけを書く）")
    func ticketRoundTripsThroughReferenceFile() throws {
        let ref = try makeReference(book: Self.localBook).with(reopenTicketToken: "abc.DEF-_9")
        let data = try ref.encodedJSON()
        let back = try StackNestBookReference.parse(data)
        #expect(back == ref)
        #expect(back.reopenTicket == StackNestReopenTicket(token: "abc.DEF-_9", port: 50123))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["reopenTicket"] as? String == "abc.DEF-_9")
        #expect(try LegacyReferenceReader.parse(data).startPage == 41, "券を知らない読み手も開ける")
    }

    @Test("券は Codable で保存して読み直せる")
    func ticketSurvivesCodable() throws {
        let t = try #require(StackNestReopenTicket(token: "abc.def", port: 50123))
        #expect(try JSONDecoder().decode(StackNestReopenTicket.self, from: JSONEncoder().encode(t)) == t)
    }

    /// ビューアは券を期限なしで持ち続けるので、保存の形（キー `token`・`port`）は後の版でも読めなければならない。
    @Test("前の版が保存した JSON を読める")
    func readsSavedFormat() throws {
        let saved = Data(#"{"token":"abc.DEF-_9","port":50123}"#.utf8)
        let ticket = try JSONDecoder().decode(StackNestReopenTicket.self, from: saved)
        #expect(ticket == StackNestReopenTicket(token: "abc.DEF-_9", port: 50123))
    }

    @Test("形の外れた券は作れない",
          arguments: ["", "a b", "a\nb", "a/b", "a+b", "a=", "a~b", "券", String(repeating: "a", count: 2049)])
    func malformedTokenIsRefused(_ token: String) {
        #expect(StackNestReopenTicket(token: token, port: 50123) == nil)
    }

    @Test("範囲の外のポートでは作れない", arguments: [0, -1, 65536])
    func badPortIsRefused(_ port: Int) {
        #expect(StackNestReopenTicket(token: "a.b", port: port) == nil)
    }

    @Test("長さとポートの境目は受け付ける")
    func boundariesAreAccepted() {
        #expect(StackNestReopenTicket.maxTokenLength == 2048)
        #expect(StackNestReopenTicket(token: String(repeating: "a", count: 2048), port: 1) != nil)
        #expect(StackNestReopenTicket(token: "a", port: 65535) != nil)
    }

    @Test("保存した値の形が外れていれば読まない（エラーの文にも券を出さない）",
          arguments: [#"{"token":"SECRET TICKET","port":1}"#, #"{"token":"SECRETTICKET","port":0}"#])
    func decodingMalformedSavedDataThrows(_ json: String) {
        let error = #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(StackNestReopenTicket.self, from: Data(json.utf8))
        }
        guard let error, case .dataCorrupted = error else {
            Issue.record("dataCorrupted ではない")
            return
        }
        #expect(!(String(reflecting: error) + error.localizedDescription).contains("SECRET"))
    }

    @Test("券は文字列にしても（description・debugDescription・dump）出てこない")
    func ticketIsNeverPrinted() throws {
        let ref = try makeReference(book: Self.localBook).with(reopenTicketToken: "SECRETTICKET")
        let ticket = try #require(ref.reopenTicket)
        var dumped = ""
        dump(ref, to: &dumped)
        dump(ref.reopenTicket as Any, to: &dumped)
        let printed = dumped + "\(ref)" + String(reflecting: ref) + "\(ticket)" + String(reflecting: ticket)
        #expect(!printed.contains("SECRETTICKET"))
        #expect("\(ref)".contains("reopenTicket: <redacted>"))
        #expect("\(ticket)".contains("<redacted>"))
    }

    @Test("券の無い参照ファイルは、説明にも dump にも券の項目を出さない")
    func absentTicketIsNotMentioned() throws {
        let ref = try makeReference(book: Self.localBook)
        var dumped = ""
        dump(ref, to: &dumped)
        #expect(!(dumped + "\(ref)").contains("reopenTicket"))
    }

    @Test("参照ファイルの券の形が外れていても開け、券だけが nil になる", arguments: [
        "valid", "number", "empty", "space", "missing", "null", "array", "object", "tooLong",
    ])
    func malformedTicketDoesNotRefuseReference(variant: String) throws {
        let data: Data
        switch variant {
        // 対照: 同じ book で、正しい券なら付く（ほかの場合が book のせいで nil になっていないことを示す）。
        case "valid": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": "a.b"])
        case "number": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": 12])
        case "empty": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": ""])
        case "space": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": "a b"])
        case "null": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": NSNull()])
        case "array": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": ["a.b"]])
        case "object": data = StackNestBookReferenceTests.json(["book": Self.localBook, "reopenTicket": ["token": "a.b"]])
        case "tooLong":
            data = StackNestBookReferenceTests.json(
                ["book": Self.localBook, "reopenTicket": String(repeating: "a", count: 2049)])
        default: data = StackNestBookReferenceTests.json(["book": Self.localBook])
        }
        let ref = try StackNestBookReference.parse(data)
        #expect((ref.reopenTicket != nil) == (variant == "valid"))
        expectOtherFieldsRead(ref, book: Self.localBook)
    }

    @Test("book が http の 127.0.0.1 でない・ポートが書かれていない・0 なら、正しい券でも付けない", arguments: [
        "http://192.168.0.2:50123/b", "http://localhost:50123/b", "http://[::1]:50123/b",
        "http://127.0.0.1.example.com:50123/b", "http://127.0.0.1/b", "http://127.0.0.1:0/b", "https://127.0.0.1:50123/b",
    ])
    func ticketNeedsLoopbackBookWithPort(book: String) throws {
        let parsed = try StackNestBookReference.parse(
            StackNestBookReferenceTests.json(["book": book, "reopenTicket": "a.b"]))
        #expect(parsed.reopenTicket == nil)
        expectOtherFieldsRead(parsed, book: book)
        #expect(try makeReference(book: book).with(reopenTicketToken: "a.b").reopenTicket == nil)
    }

    @Test("book の scheme の大文字小文字は問わない")
    func schemeIsCaseInsensitive() throws {
        let ticket = try #require(try makeReference(book: "HTTP://127.0.0.1:50123/b").with(reopenTicketToken: "a.b").reopenTicket)
        #expect(ticket == StackNestReopenTicket(token: "a.b", port: 50123))
    }

    private func expectOtherFieldsRead(_ ref: StackNestBookReference, book: String,
                                       sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(ref.title == "Example Book", sourceLocation: sourceLocation)
        #expect(ref.bookURL.absoluteString == book, sourceLocation: sourceLocation)
        #expect(ref.token == "secret-token-value", sourceLocation: sourceLocation)
        #expect(ref.pageCount == 180, sourceLocation: sourceLocation)
        #expect(ref.direction == .rightToLeft, sourceLocation: sourceLocation)
        #expect(ref.startPage == 41, sourceLocation: sourceLocation)
    }

    @Test("券の無い参照ファイルのバイト列は、券を付けて外した後も golden と同じ")
    func encodingWithoutTicketMatchesGolden() throws {
        let golden = try DocumentationSamples.data("reference-v1.stacknestbook")
        let plain = try StackNestBookReferenceEncodingTests.goldenReference()
        #expect(plain.reopenTicket == nil)
        #expect(try plain.encodedJSON() == golden)
        let ticketed = plain.with(reopenTicketToken: "a.b")
        #expect(ticketed != plain)
        #expect(try ticketed.encodedJSON() != golden)
        #expect(try ticketed.with(reopenTicketToken: nil).encodedJSON() == golden)
        #expect(ticketed.with(reopenTicketToken: "a b") == plain, "形の外れた文字列は前の券を残さない")
    }

    @Test("組と券は、片方を差し替えてももう片方を保つ")
    func replacingOneKeepsTheOther() throws {
        let group = try StackNestHandoffGroup(id: "ZXhhbXBsZS1oYW5kb2Zm", index: 1, count: 3)
        let ticket = try #require(StackNestReopenTicket(token: "a.b", port: 50123))
        let ticketFirst = try makeReference(book: Self.localBook).with(reopenTicketToken: "a.b").with(handoff: group)
        #expect(ticketFirst.reopenTicket == ticket)
        #expect(ticketFirst.handoff == group)
        let groupFirst = try makeReference(book: Self.localBook, handoff: group).with(reopenTicketToken: "a.b")
        #expect(groupFirst == ticketFirst)
        #expect(ticketFirst.with(handoff: nil).reopenTicket == ticket)
    }
}
