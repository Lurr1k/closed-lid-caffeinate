import Darwin

enum SessionSocket {
    static let label = "local.closed-lid-caffeinate.sleep"
    static let path = "/var/run/\(label).sock"
    static let defaultMinutes: UInt32 = 120
    static let startDefault: UInt8 = 1
    static let startCustom: UInt8 = 2
    static let heartbeat: UInt8 = 3
    static let heartbeatInterval = 30
    static let heartbeatTimeout = 120

    struct StartRequest {
        let minutes: UInt32
        let requiresHeartbeat: Bool
    }

    enum Reply: UInt8 {
        case started = 1, stopped, busy, alreadyDisabled, failed, restoring, unauthorized
        case lowBattery, tooHot
    }

    static func connectToHelper() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            path.utf8CString.withUnsafeBytes { destination.copyBytes(from: $0) }
        }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              withUnsafePointer(to: &address, {
                  $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                      connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                  }
              }) == 0 else {
            close(fd)
            return nil
        }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == 0,
              suppressBrokenPipe(fd) else {
            close(fd)
            return nil
        }
        return fd
    }

    @discardableResult
    static func suppressBrokenPipe(_ fd: Int32) -> Bool {
        var enabled: Int32 = 1
        return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled,
                          socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    @discardableResult
    static func sendByte(_ byte: UInt8, to fd: Int32) -> Bool {
        var byte = byte
        return send(fd, &byte, 1, 0) == 1
    }

    static func sendStart(minutes: UInt32?, to fd: Int32) -> Bool {
        guard let minutes else { return sendByte(startDefault, to: fd) }
        // Custom starts carry four bytes of unsigned minutes in network byte order.
        let request = [startCustom] + (0..<4).reversed().map {
            UInt8(truncatingIfNeeded: minutes >> ($0 * 8))
        }
        return request.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) == $0.count }
    }

    static func receiveStart(from fd: Int32) -> StartRequest? {
        let deadline = ContinuousClock.now + .seconds(1)
        var request = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        var minutes: UInt32 = 0
        for index in 0...4 {
            var byte: UInt8 = 0
            while true {
                let remaining = deadline - ContinuousClock.now
                guard remaining > .zero else { return nil }
                let (seconds, attoseconds) = remaining.components
                let milliseconds = seconds * 1_000 + attoseconds / 1_000_000_000_000_000
                let ready = poll(&request, 1, Int32(milliseconds + 1))
                if ready < 0, errno == EINTR { continue }
                guard ready == 1, ContinuousClock.now < deadline else { return nil }
                let received = recv(fd, &byte, 1, 0)
                if received < 0, errno == EINTR || errno == EAGAIN { continue }
                guard received == 1 else { return nil }
                break
            }
            if index == 0 {
                if byte == startDefault {
                    return StartRequest(minutes: defaultMinutes, requiresHeartbeat: false)
                }
                guard byte == startCustom else { return nil }
            } else {
                minutes = (minutes << 8) | UInt32(byte)
            }
        }
        guard minutes > 0 else { return nil }
        return StartRequest(minutes: minutes, requiresHeartbeat: true)
    }
}
