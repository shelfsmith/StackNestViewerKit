import Foundation

/// 開き直しの券。ビューアの履歴などから、StackNest が前に渡した本を後で開き直すよう、同じ Mac の StackNest に頼むための値。
/// 参照ファイルの鍵の期限が切れた後でも、StackNest が終了している間でも頼める。頼むと StackNest が新しい参照ファイルを
/// 渡し直す（券で本を直接読めるわけではない）。
///
/// 参照ファイルの `reopenTicket`（`StackNestBookReference.reopenTicket`）から得る。ビューアは中身を解釈せず、履歴などと
/// いっしょに `Codable` で保存しておける。
///
/// 券は秘密として扱う。`description`・`debugDescription`・`dump` は券を `<redacted>` にするが、`Codable` の書き出しには
/// 券がそのまま入る。保存先はほかのアプリやユーザーから読めない場所にし、共有や書き出しの対象にしない。
///
/// A ticket for asking StackNest on the same Mac to reopen a book it handed over earlier, from a viewer's history for
/// example. It can be used after the reference file's token has expired, and while StackNest isn't running. StackNest
/// responds by handing over a new reference file; the ticket itself doesn't give access to the book.
///
/// It comes from the reference file's `reopenTicket` (`StackNestBookReference.reopenTicket`). Viewers don't interpret
/// it; they can save it with `Codable` alongside their history.
///
/// Treat the ticket as a secret. `description`, `debugDescription` and `dump` redact it, but `Codable` output contains
/// it as is, so save it where other apps and users can't read it, and leave it out of anything shared or exported.
public struct StackNestReopenTicket: Sendable, Hashable, Codable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    /// 券の文字列（秘密）。
    package let token: String
    /// 券を送る先の 127.0.0.1 のポート。
    package let port: Int

    /// 券の長さの上限（文字数）。 / The largest accepted ticket length, in characters.
    public static let maxTokenLength = 2048

    /// 形の合わない値では nil。券は 1〜`maxTokenLength` 文字の ASCII の英数字と `-`・`_`・`.`、ポートは 1〜65535。
    ///
    /// Returns nil for malformed values. The ticket is 1 to `maxTokenLength` ASCII letters, digits, `-`, `_` and `.`;
    /// the port is 1 to 65535.
    public init?(token: String, port: Int) {
        guard Self.isAcceptable(token: token), (1...65535).contains(port) else { return nil }
        self.token = token
        self.port = port
    }

    /// 参照ファイルの券の文字列と本の基点から作る。基点が `http` の 127.0.0.1 でない・ポートが書かれていないなら nil
    /// （券は同じ Mac の StackNest の `http` の口にだけ送るもの。ポートは推測しない）。
    init?(token: String, bookURL: URL) {
        guard bookURL.scheme?.lowercased() == "http", bookURL.host(percentEncoded: false) == "127.0.0.1",
              let port = bookURL.port
        else { return nil }
        self.init(token: token, port: port)
    }

    private enum CodingKeys: String, CodingKey {
        case token, port
    }

    /// 保存した値を読む。`init(token:port:)` が受け付けない値は `DecodingError.dataCorrupted` を投げる。
    ///
    /// Reads a saved value. Throws `DecodingError.dataCorrupted` for values `init(token:port:)` refuses.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let token = try container.decode(String.self, forKey: .token)
        let port = try container.decode(Int.self, forKey: .port)
        guard let ticket = Self(token: token, port: port) else {
            // 受け取った値は文に入れない（券がログに残らないように）。
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Malformed reopen ticket"))
        }
        self = ticket
    }

    /// base64url の文字と、区切りの `.` だけを通す。
    private static func isAcceptable(token: String) -> Bool {
        let scalars = token.unicodeScalars
        guard (1...maxTokenLength).contains(scalars.count) else { return false }
        return scalars.allSatisfy { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "-", "_", ".": return true
            default: return false
            }
        }
    }

    /// 券を伏せた説明。 / A description with the ticket redacted.
    public var description: String { "StackNestReopenTicket(token: <redacted>, port: \(port))" }

    /// `description` と同じ（伏せ字つき）。 / Same as `description` (redacted).
    public var debugDescription: String { description }

    /// `dump` などの反映。券は `<redacted>`。 / The mirror used by `dump` and friends; the ticket is `<redacted>`.
    public var customMirror: Mirror {
        Mirror(self, children: [("token", "<redacted>"), ("port", port)] as [Mirror.Child], displayStyle: .struct)
    }
}
