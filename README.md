<p align="center">
  <img src="assets/icon.svg" width="128" alt="Closed Lid Caffeinate icon: a coffee cup on a monitor screen">
</p>

<h1 align="center">Closed Lid Caffeinate</h1>

<p align="center">
  Keep your MacBook working with the lid closed.<br>
  A small menu bar app for local agents, long builds and other jobs that shouldn't stop when you shut the lid.
</p>

---

## ✨ At a glance

- ☕ **One click** — start a 2-hour session or choose your own time.
- 🌙 **Lives in the menu bar** — no Dock icon, no windows.
- 🔒 **Starts off every time** — it only keeps the Mac awake when you ask it to.
- 🛟 **Stops itself safely** — low battery, overheating, or the app going away all restore normal sleep.

> **Requires:** macOS 13 or later and Xcode Command Line Tools.

---

## 🚀 Install

1. **Build** the installer:
   ```sh
   ./build.sh
   ```
   It builds for your Mac's own chip (Apple silicon or Intel).

2. **Install** by opening `build/Closed Lid Caffeinate.pkg`.
   macOS asks for your admin password, because the app installs a small helper that controls sleep.

3. **Open** Closed Lid Caffeinate from **Applications**.

> ℹ️ This is a local build, so it uses ad hoc code signatures rather than a developer certificate.

### Upgrading from an older version

The installer won't replace a running helper, so remove the old version first:

```sh
sudo ./packaging/uninstall.sh
sudo installer -pkg "build/Closed Lid Caffeinate.pkg" -target /
```

Quit the app before running these.

---

## ☕ How to use it

1. Click the **moon** in the menu bar.
2. Choose **Keep Awake for 2 Hours**, or **Custom Time…** to set hours and minutes (at least 1 minute).
3. Wait until the icon changes to a **filled cup**, then close the lid.
4. When you're done, choose **Stop Keeping Awake** or quit the app.

### It stops on its own when…

| Situation | What happens |
| --- | --- |
| ⏱️ Your chosen time runs out | Normal sleep returns |
| 🔋 Battery drops to 15% or lower while unplugged | Normal sleep returns |
| 🌡️ macOS reports a critical temperature | Normal sleep returns |
| 👤 A different user logs in at the Mac | Normal sleep returns |
| ❌ The app quits or disconnects | Normal sleep returns |
| 🧊 During a custom session, the app stops responding for 2 minutes | Normal sleep returns |

> ⚠️ **Keep it ventilated.** Put the Mac on a hard surface, not in a bag or on a bed. While a session runs, the **whole Mac** won't sleep, whether from the lid or from being idle. The screen can still turn off, and the app doesn't stop any other programs.

---

## 🗑️ Uninstall

Quit the app, then run this from the project folder:

```sh
sudo ./packaging/uninstall.sh
```

It only removes the helper once any active sleep override has been cleared.

---

## 🛠️ How it works

<details>
<summary><strong>Sleep recovery details</strong></summary>

- The helper runs as root and changes only one setting: `pmset disablesleep`.
- It won't start if sleep is already disabled by something else.
- Before changing anything, it writes a recovery marker that survives a shutdown.
- launchd restarts the helper if it crashes and starts it at every normal boot. On start, it restores sleep before accepting a new session, and keeps retrying if macOS rejects the change.

**Good to know**

- After a session, macOS may show an explicit `SleepDisabled 0` where it previously used its default. Both mean sleep works normally.
- Avoid changing `disablesleep` with another tool during a session. macOS has only one shared setting for it.
- If the helper is removed or disabled mid-session and can't recover, restore sleep yourself:
  ```sh
  sudo /usr/bin/pmset disablesleep 0
  ```

</details>

---

## ✅ Tested

<details>
<summary><strong>Results so far</strong></summary>

- **v1.0** on an Apple M5 MacBook Pro (macOS 27.2.1) ran on battery for 71 seconds with the lid closed. The longest gap between samples was 2.1 seconds. Stop restored `SleepDisabled 0`, and a live test confirmed recovery after the app disconnected.
- **v1.1** accepted a 4-hour 15-minute custom session in an open-lid test and restored `SleepDisabled 0` on Stop. Isolated launchd tests covered custom expiry, apps that stop responding, and helper restarts.

</details>

<details>
<summary><strong>Check it on your own Mac</strong></summary>

1. Unplug external displays and the charger. Keep the battery above 15%.
2. In Terminal, start a timestamp log:
   ```sh
   while true; do date '+%s'; sleep 2; done > /tmp/closed-lid-check.log
   ```
3. Start a session, close the lid for 60 seconds, then open it again.
4. Stop the loop with **Control-C** and check the log. The timestamps should continue through the time the lid was closed, with no long gap.
5. Choose **Stop Keeping Awake**, then run `pmset -g` and confirm `SleepDisabled` is missing or `0`.
6. Start another session with the lid open, then force-quit the app. Check that `SleepDisabled` returns to `0`.

</details>
