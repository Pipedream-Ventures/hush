<p align="center"><img src="docs/hush.png" width="128" alt=""></p>
<h1 align="center">Hush</h1>
<p align="center">See which app is making noise on your Mac and mute it from the menu bar or Terminal.</p>

<p align="center"><img src="docs/menu.png" width="380" alt="The Hush menu showing a Simulator app and Terminal playing, a muted web view, and a second Mac with nothing playing"></p>

Hush lists every app playing audio, including the helper processes browsers, web views and the iOS Simulator use to play it, and mutes any of them with one click. The app keeps playing. You just don't hear it.

```sh
hush             # See what's playing
hush chrome      # Mute Chrome
hush silence     # Mute everything except music and calls
hush unmute all  # Hear everything again
```

## Install

You'll need macOS 14.4 or later and Swift 6 (`xcode-select --install`).

```sh
git clone https://github.com/Pipedream-Ventures/hush.git && cd hush && ./install.sh
```

Hush installs in `~/Applications`, links `hush` in `/usr/local/bin` or `~/.local/bin` and starts at login. Run `./install.sh` again to update.

## How it works

Hush groups audio by the app responsible for it, so a video in a web view shows up under the app that opened it instead of as `com.apple.WebKit.GPU`. Click the speaker (or the row) to mute it with a Core Audio process tap. Hover a row to quit just the helper processes playing audio. The app itself is never killed.

**Silence** mutes everything playing right now except Music, Spotify, Podcasts, FaceTime, Zoom, TV, Slack and QuickTime Player.

## Other Macs

Run Hush on each Mac and put them on the same [Tailscale](https://tailscale.com) network. Try `hush --host mac-studio` with the other Mac's Tailscale name. To show it in the menu:

```sh
defaults write fyi.hush peers -array mac-studio
```

Then quit and reopen Hush. Each Mac's section shows its name, its kind and whether it's online.

Hush accepts commands on port 47474 from localhost and Tailscale addresses (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`) only. Any device on your tailnet that can reach that port can control Hush.

## FAQ

**Why does macOS ask for System Audio Recording?**

The first time you mute an app, macOS asks for permission to route its audio through a silent tap. Hush records nothing. You can change access in System Settings → Privacy & Security → Screen & System Audio Recording.

**Where's the icon?**

On a MacBook, the notch can hide it. Hold ⌘ and drag other menu bar icons to make room, or use `hush` in Terminal.

**Does muting survive a restart?**

No. Quitting Hush removes its taps and everything plays again.

## License

[MIT](LICENSE)

---

<p align="center">
  <a href="https://github.com/Pipedream-Ventures/hush/releases">Releases</a> · <a href="CHANGELOG.md">Changelog</a>
</p>
<p align="center">
  <a href="https://github.com/Pipedream-Ventures"><img src="docs/pipedream.png" width="84" alt="Pipedream Ventures"></a><br>
  Made by <a href="https://github.com/Pipedream-Ventures">Pipedream Ventures</a>
</p>
