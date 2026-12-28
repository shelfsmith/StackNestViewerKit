import Darwin
import Dispatch

/// 127.0.0.1 のポートを、`URLSession` を通さずに確かめる。
enum LoopbackPort {
    /// 接続を拒まれたら true（待ち受けているものが無い）。つながったとき、0.2 秒で決まらないとき、確かめられないとき
    /// （サンドボックスで通信できないなど）は false。何も送らずに閉じる。
    static func refusesConnections(_ port: Int) async -> Bool {
        guard let port = UInt16(exactly: port), port != 0 else { return false }
        return await withCheckedContinuation { continuation in
            // 待つことがあるので、Swift の並行処理のスレッドを使わない。
            DispatchQueue.global(qos: .userInitiated).async {
                let code = connectError(port)
                // 接続の途中のリセットも、待ち受けが無いときに届く。
                continuation.resume(returning: code == ECONNREFUSED || code == ECONNRESET)
            }
        }
    }

    /// 接続を試したときの `errno`。つながれば 0。
    private static func connectError(_ port: UInt16) -> Int32 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return errno }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { return errno }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected == 0 { return 0 }
        guard errno == EINPROGRESS else { return errno }
        var event = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        // 127.0.0.1 ならすぐ決まる。待ち行列があふれた口では決まらないので、短く切る。
        var ready = poll(&event, 1, 200)
        while ready < 0, errno == EINTR { ready = poll(&event, 1, 200) }
        guard ready > 0 else { return ready == 0 ? ETIMEDOUT : errno }
        var code: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        return getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &code, &length) == 0 ? code : errno
    }
}
