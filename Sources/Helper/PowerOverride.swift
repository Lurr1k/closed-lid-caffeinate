import Darwin
import Foundation
import IOKit
import IOKit.ps
import OSLog

struct PowerOverride {
    private let marker = "/Library/Application Support/Closed Lid Caffeinate/restore-sleep"
    private let log = Logger(subsystem: SessionSocket.label, category: "power")

    var lidPresent: Bool {
        rootProperty("AppleClamshellState") is Bool
    }

    var batteryAllowsSession: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            if info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue { return true }
            guard let capacity = info[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { return false }
            return Double(capacity) / Double(maximum) > 0.15
        }
        return false
    }

    var isThermallyCritical: Bool {
        ProcessInfo.processInfo.thermalState == .critical
    }

    func begin(whileConnected: () -> Bool) -> SessionSocket.Reply {
        guard lidPresent, let effective = rootProperty("SleepDisabled") as? Bool,
              let configured = configuredSleepDisabled()
        else { return .failed }
        guard !effective, !configured else { return .alreadyDisabled }
        guard batteryAllowsSession else { return .lowBattery }
        guard !isThermallyCritical else { return .tooHot }

        guard whileConnected() else { return .stopped }

        // Record responsibility before changing power settings. launchd restarts the
        // helper after a crash, and recovery runs before accepting any new request.
        let fd = open(marker, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return .failed }
        let synced = fcntl(fd, F_FULLFSYNC) == 0
        close(fd)
        guard synced, syncMarkerDirectory() else { return .failed }

        guard whileConnected() else { return .stopped }
        guard runPMSet(["disablesleep", "1"]) != nil,
              waitForEffectiveState(true),
              configuredSleepDisabled() == true else { return .failed }
        return .started
    }

    @discardableResult
    func restore() -> Bool {
        var metadata = stat()
        if lstat(marker, &metadata) != 0 { return errno == ENOENT }

        if configuredSleepDisabled() != false || (rootProperty("SleepDisabled") as? Bool) != false {
            guard runPMSet(["disablesleep", "0"]) != nil,
                  waitForEffectiveState(false), configuredSleepDisabled() == false else {
                log.error("Could not restore system sleep. Retaining recovery marker.")
                return false
            }
        }
        guard unlink(marker) == 0 else { return false }
        return syncMarkerDirectory()
    }

    private func configuredSleepDisabled() -> Bool? {
        guard let output = runPMSet(["-g"]),
              output.contains("Currently in use:") || output.contains("System-wide power settings:")
        else { return nil }
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.first == "SleepDisabled" else { continue }
            if fields == ["SleepDisabled", "1"] { return true }
            if fields == ["SleepDisabled", "0"] { return false }
            return nil
        }
        return false
    }

    private func syncMarkerDirectory() -> Bool {
        let directory = (marker as NSString).deletingLastPathComponent
        let fd = open(directory, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return fsync(fd) == 0
    }

    private func rootProperty(_ key: String) -> Any? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue()
    }

    private func waitForEffectiveState(_ disabled: Bool) -> Bool {
        for _ in 0..<20 {
            if (rootProperty("SleepDisabled") as? Bool) == disabled { return true }
            usleep(100_000)
        }
        return false
    }

    private func runPMSet(_ arguments: [String]) -> String? {
        var pipeEnds: [Int32] = [-1, -1]
        guard pipe(&pipeEnds) == 0 else { return nil }
        let readEnd = FileHandle(fileDescriptor: pipeEnds[0], closeOnDealloc: true)
        let writeEnd = pipeEnds[1]
        defer { _ = readEnd }

        let executable = "/usr/bin/pmset"
        var argv = ([executable] + arguments).map { strdup($0) } + [nil]
        var environment = [strdup("LC_ALL=C"), nil]
        defer {
            argv.forEach { free($0) }
            environment.forEach { free($0) }
        }

        // Keep pmset in the launchd job's process group so it cannot outlive
        // a crash and write the stale override after the replacement rolls it back.
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            close(writeEnd)
            return nil
        }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawn_file_actions_addclose(&actions, readEnd.fileDescriptor) == 0,
              posix_spawn_file_actions_adddup2(&actions, writeEnd, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, writeEnd) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0
        else {
            close(writeEnd)
            return nil
        }

        var child: pid_t = 0
        let spawned = posix_spawn(&child, executable, &actions, nil, &argv, &environment)
        close(writeEnd)
        guard spawned == 0 else { return nil }

        let deadline = ContinuousClock.now + .seconds(5)
        var status: Int32 = 0
        while ContinuousClock.now < deadline {
            let waited = waitpid(child, &status, WNOHANG)
            if waited == child {
                guard status == 0 else { return nil }
                return String(data: readEnd.readDataToEndOfFile(), encoding: .utf8)
            }
            if waited < 0, errno != EINTR { break }
            usleep(20_000)
        }
        log.error("pmset did not complete. Restarting the helper for recovery.")
        kill(child, SIGKILL)
        exit(EXIT_FAILURE)
    }
}
