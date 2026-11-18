import Darwin

enum SessionSocket {
    static let label = "local.closed-lid-caffeinate.sleep"
    static let path = "/var/run/\(label).sock"
    static let minutes = 120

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
}
