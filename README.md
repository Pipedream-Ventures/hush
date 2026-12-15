# Hush

Menu bar app that shows which apps are playing audio and mutes them. Built for agents (browser previews, T3's browser, simulators) that make noise on Seth's Macs.

- Icon fills when anything local is playing.
- Each row is the owning app (Chromium/Electron/WebKit helpers roll up to T3 Code, Chrome, etc.; iOS sim apps show as Simulator · App).
- Speaker button mutes that app with a private Core Audio process tap (macOS 14.4+). ⊗ kills the helper processes, never the app.
- Silence agents mutes everything playing except music and call apps (`AudioMonitor.keepPlaying`).
- Peers: each Hush serves `http://<host>:47474` to localhost and the tailnet only. `defaults write fyi.hush peers -array seths-mac-studio` shows that Mac's sources too.

## CLI

```
hush                    what's playing
hush chrome             mute it (name or id, partial match)
hush unmute all
hush silence            mute everything except music and call apps
hush kill t3            kill an app's audio helpers
hush --host seths-mac-studio
```

The same binary runs the menu bar app; `hush` is a symlink to it.

## Install

```
gh api repos/Pipedream-Ventures/hush/contents/install.sh -H "Accept: application/vnd.github.raw" | bash
```

Or from a clone: `./install.sh` (builds, signs with the Apple Development identity or ad hoc, installs to `~/Applications`, registers a login item). The first mute asks for System Audio Recording permission; nothing is recorded.

Screenshot the menu: `open ~/Applications/Hush.app --args --open-menu`.
