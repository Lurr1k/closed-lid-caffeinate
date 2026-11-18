import Darwin
import Foundation
import OSLog

let power = PowerOverride()
let log = Logger(subsystem: SessionSocket.label, category: "helper")

func reply(_ value: SessionSocket.Reply, to client: Int32) -> Bool {
    SessionSocket.sendByte(value.rawValue, to: client)
}

func restore(notifying client: Int32 = -1) {
    if !power.restore() {
        if client >= 0 { _ = reply(.restoring, to: client) }
        repeat { sleep(5) } while !power.restore()
    }
}

func consoleUser() -> uid_t? {
    var info = stat()
    guard stat("/dev/console", &info) == 0, info.st_uid >= 501 else { return nil }
    return info.st_uid
}

func acceptClient(_ listener: Int32) -> Int32 {
    let client = accept(listener, nil, nil)
    guard client >= 0 else { return -1 }
    guard fcntl(client, F_SETFL, O_NONBLOCK) == 0,
          fcntl(client, F_SETFD, FD_CLOEXEC) == 0,
          SessionSocket.suppressBrokenPipe(client) else {
        close(client)
        return -1
    }
    return client
}

func handle(_ client: Int32, listener: Int32) {
    defer { close(client) }
    var uid: uid_t = 0
    var gid: gid_t = 0
    guard getpeereid(client, &uid, &gid) == 0, uid == consoleUser() else {
        _ = reply(.unauthorized, to: client)
        return
    }

    // Require a live request before making a system change. Disconnect or
    // any later byte ends the lease, including when macOS tears down the app.
    var request = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
    var byte: UInt8 = 0
    guard poll(&request, 1, 1_000) == 1,
          recv(client, &byte, 1, 0) == 1, byte == 1 else { return }

    let result = power.begin {
        recv(client, &byte, 1, MSG_PEEK) < 0 && errno == EAGAIN && uid == consoleUser()
    }
    guard result == .started else {
        if result == .failed || result == .stopped { restore(notifying: client) }
        _ = reply(result, to: client)
        return
    }

    let deadline = ContinuousClock.now + .seconds(SessionSocket.minutes * 60)
    var nextPowerCheck = ContinuousClock.now + .seconds(5)
    if reply(.started, to: client) {
        var watched = [
            pollfd(fd: client, events: Int16(POLLIN), revents: 0),
            pollfd(fd: listener, events: Int16(POLLIN), revents: 0),
        ]
        while ContinuousClock.now < deadline, uid == consoleUser() {
            if ContinuousClock.now >= nextPowerCheck {
                guard power.batteryAllowsSession, !power.isThermallyCritical else { break }
                nextPowerCheck = ContinuousClock.now + .seconds(5)
            }
            let ready = poll(&watched, nfds_t(watched.count), 1_000)
            if ready < 0, errno == EINTR { continue }
            if ready < 0 || watched[0].revents != 0 { break }
            if watched[1].revents != 0 {
                let other = acceptClient(listener)
                if other >= 0 {
                    _ = reply(.busy, to: other)
                    close(other)
                }
            }
        }
    }

    restore(notifying: client)
    _ = reply(.stopped, to: client)
}

guard geteuid() == 0 else { exit(EXIT_FAILURE) }
if CommandLine.arguments == [CommandLine.arguments[0], "--restore-only"] {
    exit(power.restore() ? EXIT_SUCCESS : EXIT_FAILURE)
}

restore()

var descriptors = UnsafeMutablePointer<Int32>(bitPattern: 1)!
var count = 0
let result = launch_activate_socket("Session", &descriptors, &count)
guard result == 0, count == 1 else {
    log.error("Could not activate the launchd socket: \(result)")
    exit(EXIT_FAILURE)
}
let listener = descriptors[0]
free(descriptors)
guard fcntl(listener, F_SETFL, O_NONBLOCK) == 0,
      fcntl(listener, F_SETFD, FD_CLOEXEC) == 0 else { exit(EXIT_FAILURE) }

while true {
    var ready = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
    if poll(&ready, 1, -1) < 0 {
        if errno == EINTR { continue }
        exit(EXIT_FAILURE)
    }
    let client = acceptClient(listener)
    if client >= 0 { handle(client, listener: listener) }
}
