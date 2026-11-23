import AppKit
import Darwin
import Dispatch

final class MenuController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let status = NSMenuItem()
    private let toggle = NSMenuItem()
    private let customTime = NSMenuItem(title: "Custom Time…", action: #selector(chooseCustomTime),
                                        keyEquivalent: "")
    private var source: DispatchSourceRead?
    private var connection: Int32?
    private var timeout: DispatchWorkItem?

    private enum State {
        case off, starting(UInt32), on(Date), stopping, restoring
    }

    private var state = State.off
    private var message = "Sleep follows macOS settings."

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.autoenablesItems = false
        menu.delegate = self
        status.isEnabled = false
        menu.addItem(status)
        toggle.target = self
        toggle.action = #selector(toggleSession)
        menu.addItem(toggle)
        customTime.target = self
        menu.addItem(customTime)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Closed Lid Caffeinate", action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        item.menu = menu
        updateMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        disconnect()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateMenu()
    }

    private func updateMenu() {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        let symbol: String
        customTime.isEnabled = false
        switch state {
        case .off:
            status.title = message
            toggle.title = "Keep Awake for 2 Hours"
            toggle.isEnabled = true
            customTime.isEnabled = true
            symbol = "moon.zzz"
        case .starting:
            status.title = "Starting…"
            toggle.title = "Cancel"
            toggle.isEnabled = true
            symbol = "cup.and.saucer"
        case .on(let deadline):
            if !Calendar.current.isDateInToday(deadline) { formatter.dateStyle = .medium }
            status.title = "Lid-closed sleep off until \(formatter.string(from: deadline))"
            toggle.title = "Stop Keeping Awake"
            toggle.isEnabled = true
            symbol = "cup.and.saucer.fill"
        case .stopping, .restoring:
            status.title = "Restoring normal sleep…"
            toggle.title = "Stop Keeping Awake"
            toggle.isEnabled = false
            symbol = "cup.and.saucer"
        }
        let description = "Closed Lid Caffeinate. \(status.title)"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
        item.button?.toolTip = description
        item.button?.setAccessibilityLabel(description)
    }

    @objc private func toggleSession() {
        switch state {
        case .off: start(customMinutes: nil)
        case .starting, .on:
            guard let connection else { return }
            if SessionSocket.sendByte(0, to: connection) {
                state = .stopping
                updateMenu()
            } else {
                finish("Helper disconnected. Sleep recovery is automatic.")
            }
        case .stopping, .restoring: break
        }
    }

    @objc private func chooseCustomTime() {
        guard case .off = state else { return }
        let alert = NSAlert()
        alert.messageText = "Keep Awake for a Custom Time"
        alert.informativeText = "Enter hours and minutes. The Mac will resume normal sleep when the timer ends."
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")

        let hours = NSTextField(string: "0")
        let minutes = NSTextField(string: "30")
        hours.setAccessibilityLabel("Hours")
        minutes.setAccessibilityLabel("Minutes")
        let fields = NSGridView(views: [
            [NSTextField(labelWithString: "Hours"), hours],
            [NSTextField(labelWithString: "Minutes"), minutes],
        ])
        fields.rowSpacing = 8
        hours.widthAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        hours.nextKeyView = minutes
        fields.frame.size = fields.fittingSize
        alert.accessoryView = fields
        alert.window.initialFirstResponder = hours
        NSApp.activate(ignoringOtherApps: true)

        while alert.runModal() == .alertFirstButtonReturn {
            let hoursText = hours.stringValue.trimmingCharacters(in: .whitespaces)
            let minutesText = minutes.stringValue.trimmingCharacters(in: .whitespaces)
            if let hourCount = UInt32(hoursText.isEmpty ? "0" : hoursText),
               let minuteCount = UInt32(minutesText.isEmpty ? "0" : minutesText),
               minuteCount < 60,
               let total = UInt32(exactly: UInt64(hourCount) * 60 + UInt64(minuteCount)),
               total > 0 {
                start(customMinutes: total)
                return
            }
            alert.informativeText = "Enter whole hours and 0–59 minutes. The total must fit between 1 and 4,294,967,295 minutes."
            alert.window.makeFirstResponder(hours)
        }
    }

    private func start(customMinutes: UInt32?) {
        guard let fd = SessionSocket.connectToHelper() else {
            finish("Helper unavailable. Install from the app package.")
            return
        }
        guard SessionSocket.sendStart(minutes: customMinutes, to: fd) else {
            close(fd)
            finish("Could not start a session. Try again.")
            return
        }
        connection = fd
        state = .starting(customMinutes ?? SessionSocket.defaultMinutes)
        updateMenu()

        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        reader.setEventHandler { [weak self] in self?.readReply(fd) }
        reader.setCancelHandler { close(fd) }
        source = reader
        reader.resume()

        let timeout = DispatchWorkItem { [weak self] in
            self?.finish("Helper didn’t respond. Sleep recovery is automatic.")
        }
        self.timeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: timeout)
    }

    private func readReply(_ fd: Int32) {
        var byte: UInt8 = 0
        let size = recv(fd, &byte, 1, 0)
        if size < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard size == 1, let reply = SessionSocket.Reply(rawValue: byte) else {
            finish("Helper disconnected. Sleep recovery is automatic.")
            return
        }
        timeout?.cancel()
        timeout = nil
        switch reply {
        case .started:
            if case .starting(let minutes) = state {
                state = .on(Date().addingTimeInterval(TimeInterval(minutes) * 60))
            }
            updateMenu()
        case .restoring:
            state = .restoring
            updateMenu()
        case .stopped: finish("Sleep follows macOS settings.")
        case .busy: finish("Another Closed Lid Caffeinate session is active.")
        case .alreadyDisabled: finish("System sleep is already disabled.")
        case .unauthorized: finish("Only the active Mac user can start a session.")
        case .lowBattery: finish("Plug in or charge above 15% to start.")
        case .tooHot: finish("Let your Mac cool down before starting.")
        case .failed: finish("Could not disable sleep on this Mac.")
        }
    }

    private func finish(_ message: String) {
        disconnect()
        self.message = message
        state = .off
        updateMenu()
    }

    private func disconnect() {
        timeout?.cancel()
        timeout = nil
        if let connection { shutdown(connection, SHUT_RDWR) }
        source?.cancel()
        source = nil
        connection = nil
    }
}

let application = NSApplication.shared
let controller = MenuController()
application.setActivationPolicy(.accessory)
application.delegate = controller
application.run()
