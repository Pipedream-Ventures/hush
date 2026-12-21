# Changelog

## [Unreleased]

### Fixed

- Apps show as muted only once they're actually silent. Until then Hush says "Muting…", or "Couldn't mute" with the reason.
- `hush <app>` and `hush silence` wait for the mute to take hold, and exit with an error if it doesn't.
- A mute that fails stops there instead of retrying every second. Mute the app again to retry.
- `hush open` opens the menu when Hush is already running, even with the menu bar icon hidden.

## [0.3.1] - 2026-12-19

### Added

- `hush statusbar on|off` to show or hide the macOS menu bar badge while keeping CLI mode running.
- Auto-starts Hush in the background when you run `hush` from Terminal and it isn't open yet.
- `hush --version`.

## [0.3.0] - 2026-12-18

### Changed

- A new icon and menu bar key that shows when something is playing, muted or quiet.
- A redesigned menu that fits its content, with a dark backdrop that moves while something plays, a live level meter and hover controls.
- Simulator apps show their own name and icon, and web views show as Web content instead of com.apple.WebKit.GPU.
- Each Mac shows its real name, what kind of Mac it is and whether it's online.
- Install with git over HTTPS. Hush is now MIT licensed.

## [0.2.0] - 2026-12-15

### Added

- A new Hush icon for Finder and System Settings.
- A quick start with a screenshot, terminal commands and instructions for connecting another Mac.

## [0.1.0] - 2026-12-15

### Added

- See which apps are playing audio and mute them from the menu bar or Terminal.
- Find noisy browser helpers under the app that launched them.
- Silence agents while keeping apps like Music and Zoom playing.
- See and mute apps on another Mac over Tailscale.

[Unreleased]: https://github.com/Pipedream-Ventures/hush/compare/v0.3.1...HEAD
[0.3.1]: https://github.com/Pipedream-Ventures/hush/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/Pipedream-Ventures/hush/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/Pipedream-Ventures/hush/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Pipedream-Ventures/hush/releases/tag/v0.1.0
