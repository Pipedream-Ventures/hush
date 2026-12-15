<p align="center"><img src="docs/hush.png" width="112" alt=""></p>
<h1 align="center">Hush</h1>
<p align="center">See which app is making noise on your Mac and mute it from the menu bar or Terminal.</p>

<p align="center"><img src="docs/menu-both-macs.png" width="350" alt="Hush showing two simulators playing audio on a Mac Studio, with a mute button next to each one"></p>

```sh
hush             # See what's playing
hush chrome      # Mute Chrome
hush silence     # Silence agents
```

## Install

You’ll need macOS 14.4 or later, Swift 6 and the [GitHub CLI](https://cli.github.com/) signed in with access to this repo.

```sh
gh repo clone Pipedream-Ventures/hush && cd hush && ./install.sh
```

Already cloned it? Run `./install.sh`. Hush installs in `~/Applications`, links `hush` in `/usr/local/bin` or `~/.local/bin` and starts at login.

## How it works

When an agent starts a video in T3’s browser, Hush shows **T3 Code** instead of a list of browser helpers. Click the speaker to mute the app with a Core Audio process tap. The video keeps playing. Click again to hear it, or run `hush unmute all`.

**Silence agents** mutes everything playing right now except Music, Spotify, Podcasts, FaceTime, Zoom, TV, Slack and QuickTime Player. It also mutes calls in a browser.

## FAQ

**Why does macOS ask for System Audio Recording?**

The first time you mute an app, macOS asks for permission to route its audio through a silent tap. Hush records nothing. You can change access in System Settings → Privacy & Security → Screen & System Audio Recording.

**Where’s the icon?**

On a MacBook, the notch can hide the speaker. Hold ⌘ and drag another menu bar icon to make room, or use `hush` in Terminal.

**Can I mute a simulator on another Mac?**

Run Hush on both Macs and connect them to the same Tailscale network. Try `hush --host mac-studio` with the other Mac’s Tailscale name. To keep it in the menu, run `defaults write fyi.hush peers -array mac-studio`, then quit and reopen Hush.

Hush accepts commands on port 47474 from localhost and Tailscale addresses. The peers list controls which Macs appear in the menu. Any device that can reach that port over Tailscale can control Hush.

---

<p align="center">
  <a href="https://github.com/Pipedream-Ventures/hush/releases">Releases</a> · <a href="CHANGELOG.md">Changelog</a>
</p>
<p align="center">
  <a href="https://github.com/Pipedream-Ventures"><img src="docs/pipedream.png" width="84" alt="Pipedream Ventures"></a><br>
  Made by <a href="https://github.com/Pipedream-Ventures">Pipedream Ventures</a>
</p>
