# NotchPulse

A tiny menu-bar-less Mac app that lives in the notch. It shows live CPU and memory
in the "ears" either side of the notch; **hover over it (or click)** and it expands into a panel with:

- CPU load, sparkline, core count and CPU temperature
- Memory used / total
- Network down / up with a sparkline
- Battery (level, charging, time remaining) or thermal state on desktop Macs
- Disk free space
- Top 3 processes by CPU, each with a quit button (click ×, then **Quit?** to confirm)
- **Pomodoro timer**: 25 min work / 5 min break (lengths in Settings) or a custom timer.
  While it runs, the countdown shows beside the closed notch.
- **Now playing** for Spotify and Music, with previous / play-pause / next
- **File shelf**: drag a file onto the notch to park it, drag it out anywhere later
  (double-click opens it). Files are referenced, not copied.

**Alerts** send a notification and make a glowing strip appear under the notch when CPU stays
above 90% for a minute, the battery drops to 20%, or the disk has less than 10 GB free
(all adjustable, each repeats at most every 30 minutes).

**Settings** (right-click the notch › Settings…, or the gear in the panel): hover to open and its delay,
which tiles show and their order, refresh rate, °C / °F, Pomodoro lengths and alert thresholds.

Right-click the notch for quick toggles: **Show CPU & RAM beside notch** (turn it off and the closed state is
exactly the size of the notch), **Open on Hover**, **Launch at Login**, **Settings…** and **Quit**.
On Macs without a notch it draws a black pill at top-centre instead.

Requires macOS 13+. Native Swift/SwiftUI, no dependencies, no sandbox, no network access.

### Lightweight by design

Idle, NotchPulse uses about 0.1% CPU and ~26 MB of memory:

- While closed it reads a few kernel counters every 2 s (adjustable to 5 s) and runs no child processes.
  SwiftUI only redraws when a number shown beside the notch actually changes.
- `ps`, the temperature sensor and the sparklines only run while the panel is open.
- Hover uses an AppKit tracking area, which is event-driven, so there is no mouse polling.
- Now playing listens for the notifications Spotify and Music already broadcast, with no polling.
  AppleScript only runs when you press a button, or once when the panel opens.
- The Pomodoro countdown's 1 s timer exists only while it is running. The alert glow animates
  for a few seconds and then holds still.

### Permissions and caveats

- **Now playing** asks for Automation permission ("NotchPulse wants to control Spotify/Music") the first time.
  It never launches a player that isn't already running.
- **Notifications** need the bundled app (`./scripts/build.sh`); under `swift run` alerts are only logged.
- **CPU temperature** comes from a private IOKit (IOHIDEventSystem) API, the same one the Stats app uses.
  If a macOS update breaks it, the tile falls back to the system thermal state.

## Download

Get the latest **NotchPulse.dmg** from [Releases](https://github.com/rahul-adhikari-dev/notchpulse/releases/latest),
open it and drag NotchPulse into Applications.

This build is not notarized by Apple yet, so the first launch is blocked. To open it:

- **macOS 15 (Sequoia) and later:** open it once, then go to **System Settings › Privacy & Security**,
  scroll down and click **Open Anyway**.
- **macOS 13–14:** right-click NotchPulse in Applications and choose **Open**, then **Open** again.
- Or in Terminal: `xattr -dr com.apple.quarantine /Applications/NotchPulse.app`

You only need to do this once.

## Run it

```bash
swift run            # quick test from Terminal
```

or open `Package.swift` in Xcode and press Run.

## Build a distributable app

```bash
./scripts/build.sh
```

This produces `dist/NotchPulse.app` (with the app icon from `Resources/`), plus a `.dmg` and `.zip`.
It builds for your Mac's own chip. That is all a notch Mac needs, since every notch Mac is Apple silicon.
A universal build (`ARCHS="arm64 x86_64" ./scripts/build.sh`) needs full Xcode, not just the Command Line Tools.

## Distribution without the App Store

You don't need the App Store. The pieces:

1. **Apple Developer Program ($99/yr)** gives you a *Developer ID Application* certificate.
   Without it, the app is only ad-hoc signed and every user gets a Gatekeeper warning
   (on recent macOS they must go to System Settings > Privacy & Security > Open Anyway).
2. **Sign and build**
   ```bash
   SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
   BUNDLE_ID="io.github.rahul-adhikari-dev.notchpulse" VERSION=1.0.0 ./scripts/build.sh
   ```
3. **Notarize** (Apple scans it and issues a ticket so Gatekeeper trusts it)
   ```bash
   xcrun notarytool store-credentials "notchpulse-notary" \
       --apple-id you@example.com --team-id TEAMID --password <app-specific-password>
   ./scripts/notarize.sh dist/NotchPulse-1.0.0.dmg
   ```
4. **Publish** the notarized DMG on a GitHub Release (or your own site).
5. **Optional: Homebrew** so people can `brew install --cask notchpulse`. Create a repo named
   `homebrew-tap` with `Casks/notchpulse.rb`:
   ```ruby
   cask "notchpulse" do
     version "1.0.0"
     sha256 "<shasum -a 256 of the DMG>"
     url "https://github.com/rahul-adhikari-dev/notchpulse/releases/download/v#{version}/NotchPulse-#{version}.dmg"
     name "NotchPulse"
     desc "Live system metrics in the Mac notch"
     homepage "https://github.com/rahul-adhikari-dev/notchpulse"
     depends_on macos: ">= :ventura"
     app "NotchPulse.app"
   end
   ```
   Users then run `brew install --cask rahul-adhikari-dev/tap/notchpulse`.
6. **Optional: auto-updates** with [Sparkle](https://sparkle-project.org), which is the standard for
   apps distributed outside the App Store.

## Project layout

| File | What it does |
| --- | --- |
| `NotchPulseApp.swift` | App entry, borderless panel, hover tracking, expand/collapse, launch at login |
| `NotchModel.swift` | Notch geometry (notch size from the screen's safe-area insets) and UI state |
| `NotchView.swift` | The SwiftUI shape, theme, logo mark, collapsed ears and all expanded tiles |
| `AppSettings.swift` | Every preference, persisted in UserDefaults |
| `SettingsWindow.swift` | The Settings window (General, Tiles, Alerts) |
| `SystemMetrics.swift` | CPU (Mach), memory (vm_statistics64), network (getifaddrs), battery (IOKit), disk, top processes |
| `Temperature.swift` | CPU die temperature via the private IOHIDEventSystem API (loaded with dlsym) |
| `MetricsStore.swift` | Polling loop; heavy work only when open |
| `Alerts.swift` | CPU / battery / disk alerts and notifications |
| `FocusTimer.swift` | Pomodoro / countdown timer |
| `NowPlaying.swift` | Spotify and Music state (distributed notifications) and controls (AppleScript) |
| `Shelf.swift` | File shelf storage (bookmarks) |
| `Resources/AppIcon.icns` | App icon, generated by `swift scripts/make_icon.swift` (`AppIcon.png` is the 1024px master) |
| `Resources/NotchPulse.entitlements` | Apple Events entitlement, used when signing with a Developer ID |

## Ideas for next

- GPU and per-app network usage
- Calendar: next meeting in the closed notch
- Sparkle auto-update and a landing page for the public release
