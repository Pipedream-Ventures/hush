<p align="center"><img src="docs/social.png" width="760" alt="HUSH"></p>
<p align="center"><strong>See which app is making noise on your Mac and mute it from the menu bar or Terminal.</strong></p>

<p align="center"><img src="docs/menu.png" width="380" alt="Hush menu showing Music, Chrome, muted Safari, and a second Mac"></p>

Hush lists every app playing audio (including background helpers spawned by browsers, web views, and the iOS Simulator) and mutes any of them with a single click. The app keeps running; you just don't hear it.

```sh
hush             # See what's playing
hush chrome      # Mute Chrome
hush silence     # Mute everything except music and calls
hush unmute all  # Hear everything again
```

## Quick start

Requires **macOS 14.4+** and **Swift 6** (`xcode-select --install`).

```sh
curl -fsSL https://raw.githubusercontent.com/Pipedream-Ventures/hush/main/install.sh | bash
```

<details>
<summary>Or clone and build locally</summary>

```sh
git clone https://github.com/Pipedream-Ventures/hush.git && cd hush && ./install.sh
```

</details>

Hush installs to `~/Applications/Hush.app`, links the `hush` CLI into `/usr/local/bin` or `~/.local/bin`, and launches at login. Re-run `./install.sh` anytime to update.

## CLI

| Command | What it does |
| --- | --- |
| `hush` | List every app currently playing or muted |
| `hush <app>` | Mute an app (partial name or bundle ID) |
| `hush unmute <app\|all>` | Unmute one app, or everything |
| `hush silence` | Mute everything except music and call apps |
| `hush kill <app>` | Quit an app's audio helper processes (never the app itself) |
| `hush open` | Open the menu, even with the menu bar icon hidden |
| `hush statusbar on\|off` | Show or hide the macOS menu bar badge (run pure CLI-only if you prefer) |
| `hush --host <name>` | Control Hush on another Mac over Tailscale |
| `hush --json` | Machine-readable JSON output |

## How it works

Hush resolves each Core Audio process back to the app responsible for it, so a rogue video inside an embedded web view shows up under the app that opened it rather than as `com.apple.WebKit.GPU`. Clicking a row (or its speaker toggle) routes that process through a private silent Core Audio process tap. Hover any row to quit just the noisy helper process.

**Silence** mutes everything playing except Music, Spotify, Podcasts, FaceTime, Zoom, TV, Slack, and QuickTime Player.

## Control other Macs

Run Hush on each Mac on the same [Tailscale](https://tailscale.com) network. Run `hush --host mac-studio` from the terminal, or pin the other Mac directly in your menu bar:

```sh
defaults write fyi.hush peers -array mac-studio
```

Quit and reopen Hush. Each Mac gets its own section with its name, hardware icon, and live online status.

Hush listens on port `47474` and only accepts connections from localhost and Tailscale addresses (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`).

## FAQ

**Why does macOS ask for System Audio Recording?**
The first time you mute an app, macOS asks for permission to attach a silent Core Audio tap. Hush records nothing and never writes audio to disk. Manage access in **System Settings → Privacy & Security → Screen & System Audio Recording**.

**Where's the menu bar icon?**
On a MacBook with a notch, macOS can hide overflow icons. Hold `⌘` and drag another menu bar icon out of the way, or control Hush from Terminal with `hush`.

**Does muting persist after quitting Hush?**
No. Quitting Hush tears down its taps immediately and audio returns to normal.

---

<p align="center">
  <a href="https://github.com/Pipedream-Ventures/hush/releases">Releases</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="LICENSE">MIT License</a> ·
  Pair with <a href="https://github.com/sethmills21/SONIC">SONIC</a>
</p>
<p align="center">
  <a href="https://github.com/Pipedream-Ventures"><img src="docs/pipedream.png" width="84" alt="Pipedream Ventures"></a><br>
  Made by <a href="https://github.com/sethmills21">Seth Miller</a> at <a href="https://github.com/Pipedream-Ventures">Pipedream Ventures</a>
</p>
