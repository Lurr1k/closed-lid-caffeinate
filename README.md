# Closed Lid Caffeinate

A native macOS menu bar app for keeping local agents and other jobs running with a MacBook lid closed. It starts off each time it opens.

## Install and use

1. Run `./build.sh` on macOS with Xcode Command Line Tools. It builds for the Mac's current architecture, targeting macOS 13 or later.
2. Open `build/Closed Lid Caffeinate.pkg`. macOS Installer asks for administrator approval to install the app and register its root sleep helper. This local build uses ad hoc executable signatures.
3. Open **Closed Lid Caffeinate** from Applications. Select the moon icon in the menu bar and choose **Keep Awake for 2 Hours** or **Custom Time…**. Custom Time takes whole hours and minutes, with a minimum of one minute. Wait for the filled cup before closing the lid.
4. Select **Stop Keeping Awake** or quit the app to restore normal sleep. The helper also ends the session when the app disconnects, the console user changes, the selected duration expires, battery charge falls to 15% or below while unplugged, or macOS reports critical thermal state. During a custom session, the helper also restores sleep if the app stops responding for two minutes.

Use a ventilated surface while running closed. The override disables system sleep, including ordinary idle and lid-triggered sleep, for the whole Mac during the session. The app does not hold the display awake or stop other processes.

## Sleep recovery

The root helper changes only `pmset disablesleep`. It declines to start if sleep is already disabled. Before it changes the setting, it records a recovery marker that survives shutdown. launchd restarts the helper after a crash and starts it on a normal boot. The helper clears the override before accepting another session and retries if macOS rejects the restore.

Restoring sleep can leave an explicit `SleepDisabled 0` setting where macOS previously used its default. Avoid changing `disablesleep` with another tool during a session because macOS exposes one shared setting. If the helper is removed or disabled during an active session and cannot recover, restore sleep manually with `sudo /usr/bin/pmset disablesleep 0`.

To uninstall, quit the app and run `sudo ./packaging/uninstall.sh` from the project directory. This removes the helper only after its pending sleep override has been cleared. Uninstall before installing a replacement build.

## Verify closed-lid operation

On an Apple M5 MacBook Pro with macOS 27.2.1, v1.0 ran on battery for 71 seconds with the lid closed. The longest gap between samples was 2.1 seconds. Stop restored `SleepDisabled 0`, and a live test confirmed recovery after a client disconnect.

The installed v1.1 helper accepted a 4-hour 15-minute custom session in an open-lid test and restored `SleepDisabled 0` on Stop. Isolated launchd tests covered custom expiry, stalled clients, and helper restart.

Disconnect external displays and keep the Mac unplugged with charge above 15%. Open Terminal and run:

```sh
while true; do date '+%s'; sleep 2; done > /tmp/closed-lid-check.log
```

Start a session and close the lid for 60 seconds. Reopen it, stop the Terminal loop with Control-C, and check the log for a gap during the closed interval. Select **Stop Keeping Awake**, then run `pmset -g` and confirm `SleepDisabled` is absent or 0. Repeat the open-lid start test and force-quit the app to check that the helper clears the setting when the app disappears.
