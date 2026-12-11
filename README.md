<p align="center">
  <img src="docs/icon.png" width="128" alt="NotchPulse icon">
</p>

<h1 align="center">NotchPulse</h1>

<p align="center">
  Live CPU and RAM in your MacBook's notch. Hover it for everything else.<br>
  <a href="https://github.com/rahul-adhikari-dev/notchpulse/releases/latest"><b>Download the latest release</b></a>
</p>

<p align="center">
  <a href="https://www.producthunt.com/products/notchpulse?utm_source=github&utm_medium=readme"><img src="https://img.shields.io/badge/Product%20Hunt-NotchPulse-FF6154?style=for-the-badge&logo=producthunt&logoColor=white" alt="NotchPulse on Product Hunt" height="28"></a>
</p>

<p align="center">
  <img src="docs/demo.gif" width="760" alt="NotchPulse: the closed notch shows CPU and RAM, then opens into a wide panel with System, Today and Tools pages">
</p>

<p align="center">
  <img src="docs/notch-closed.png" width="327" alt="Closed notch with a coding agent icon, CPU, RAM and the session count">
</p>

<p align="center">
  <img src="docs/page-system.png" width="664" alt="System page: CPU with a graph, memory, network, battery and disk meters, top processes"><br>
  <img src="docs/page-today.png" width="664" alt="Today page: week strip and next meeting, Pomodoro timer, clipboard history"><br>
  <img src="docs/page-tools.png" width="664" alt="Tools page: now playing, file shelf, quick toggles, coding agents">
</p>

A tiny Mac app that lives in the notch. It shows live CPU and memory
in the "ears" either side of the notch; **hover over it (or click)** and it opens a panel with three
pages. **Swipe sideways with two fingers** (or click the tabs) to move between them:

**System**
- CPU load, sparkline, core count and CPU temperature
- Memory used / total (same figure as Activity Monitor's "Memory Used")
- Network down / up with a sparkline
- Battery (level, charging, time remaining) or thermal state on desktop Macs
- Disk free space
- Top 3 processes by CPU, each with a quit button (click ×, then **Quit?** to confirm)

**Today**
- **Next meeting** from your Mac's Calendar (including Google / Outlook accounts added there), with a
  **Join** button for Zoom, Meet, Teams and Webex links. Within 10 minutes of a meeting the ear shows
  "MEET 4m".
- **Pomodoro timer**: 25 min work / 5 min break, or a custom timer. While it runs, the countdown
  shows beside the closed notch.
- **Clipboard history**: your last 20 text copies; click one to copy it again, pin the ones you reuse.
  Copies from password managers are never recorded, and history is kept in memory only.

**Tools**
- **Now playing** for Spotify and Music, with previous / play-pause / next
- **File shelf**: drag a file onto the notch to park it, drag it out anywhere later
  (double-click opens it). The shelf keeps a link to each file, not a copy.
- **Quick toggles**: keep the Mac awake (30 min / 1 h / 2 h / until off), dark mode, hide desktop
  icons, and sleep the display.
- **Coding agents**: every Claude Code and Codex CLI session running in a terminal, with the session's
  title and what it's doing right now: *Needs you* (waiting on an approval or a question), *Working*
  (and the command it's running), *Your turn* or *Idle*. A line underneath shows today's tokens per
  agent and your Codex plan limit. Click a session to bring its terminal to the front.

**In the closed notch**
- The ears show one thing at a time, in this order: a live event, a meeting within 10 minutes,
  the running timer, then CPU / RAM.
- **Live events**: the notch briefly widens when you plug in the charger (with the charge %),
  when AirPods or another Bluetooth device connects (with its battery when macOS reveals it),
  or when a download finishes.
- A **green dot** while any app is using the camera, an **orange dot** for the microphone, and a
  cup while keep-awake is on.
- While a **coding agent** runs, its icon sits at the left edge of the notch (orange dot: needs you,
  teal: working, blue: your turn) and the number of sessions at the right. When one needs your
  approval you get a notification (unless its terminal is already in front); when one finishes,
  the notch shows **Done**.
- The notch stays put while you swipe between desktops.

**Alerts** send a notification and make a glowing strip appear under the notch when CPU stays
above 90% for a minute, the battery drops to 20%, or the disk has less than 10 GB free
(all adjustable, each repeats at most every 30 minutes).

**Settings** (right-click the notch › Settings…, or the gear in the panel):
- **General:** hover to open and its delay, refresh rate, °C / °F and Pomodoro lengths.
- **Appearance:** which display to use, panel width (Compact, Regular or Wide), and which live events to show.
- **Tiles:** which tiles show, which page each one is on, and their order.
- **Alerts:** the alert thresholds.

Right-click the notch for quick toggles: **Show CPU & RAM beside notch** (turn it off and the closed state is
exactly the size of the notch), **Open on Hover**, **Launch at Login**, **Settings…** and **Quit**.
On Macs without a notch it draws a black pill at top-centre instead.

Requires macOS 13 or later. No account, no internet connection, nothing leaves your Mac.

### Light on your Mac

NotchPulse uses about 0.1% CPU and around 30 MB of memory while closed. It only does real work
while the panel is open, and it reacts to macOS events instead of constantly checking.

### Permissions and good to know

- **Now playing** asks once for permission to control Spotify or Music. It never opens a player that isn't running.
- **Next meeting** asks for Calendar access the first time you open the Today page.
- **Bluetooth events** ask for Bluetooth access. **Download events** are off by default because they ask for
  access to your Downloads folder; turn them on in Settings › Appearance.
- **Dark mode** asks once for permission to control System Events. **Hide icons** restarts Finder.
- **Camera / mic dots** show *that* a device is in use. macOS doesn't reveal which app is using it.
- **AirPods battery** isn't always available, so some devices show just "Connected".
- **Keep awake** ends when you quit NotchPulse.
- **Coding agents** are read from each session's own log on your Mac (`~/.claude/projects`,
  `~/.codex/sessions`); nothing is sent anywhere. Without the optional hook, *Needs you* is inferred
  after a few quiet seconds on a pending command. For exact, instant approval alerts, click
  **Install** in Settings › Agents: it adds one hook to `~/.claude/settings.json` (a backup is kept)
  and **Remove** takes it out. Codex doesn't log approval prompts, so for Codex it's always inferred.
  Hide the tile in Settings › Tiles and the check stops entirely.
- **CPU temperature** and **staying put while you switch desktops** rely on parts of macOS that Apple
  doesn't officially support. If an update breaks them, the tile shows Normal / Warm / Hot instead
  and the notch slides with the desktop.

## Download

Get the latest **NotchPulse DMG** from [Releases](https://github.com/rahul-adhikari-dev/notchpulse/releases/latest),
open it and drag NotchPulse into Applications.

This build is not notarized by Apple yet, so the first launch is blocked. To open it:

- **macOS 15 (Sequoia) and later:** open it once, then go to **System Settings › Privacy & Security**,
  scroll down and click **Open Anyway**.
- **macOS 13–14:** right-click NotchPulse in Applications and choose **Open**, then **Open** again.
- Or in Terminal: `xattr -dr com.apple.quarantine /Applications/NotchPulse.app`

You only need to do this once.

## Build from source

Developers can build it with `./scripts/build.sh` (needs Xcode or the Command Line Tools).

## License

MIT. See [LICENSE](LICENSE).
