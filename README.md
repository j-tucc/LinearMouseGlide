<h1 align="center">
  <img src="logo.svg" alt="" width="128" height="128" />
  <br />
  LinearMouse Glide
</h1>

<p align="center">
LinearMouse with smooth wheel scrolling and Windows pointer acceleration.
</p>

LinearMouse Glide is an unofficial fork of [LinearMouse](https://github.com/linearmouse/linearmouse). It has LinearMouse's features plus the ones below. Please don't report problems with it to LinearMouse.

## What's different from LinearMouse

### Smooth scrolling for mouse wheels

Each notch of the wheel glides to a stop instead of jumping, in the style of the Mouse Glide app. Trackpads and the Magic Mouse already scroll smoothly, so they're left alone.

- Set the scroll speed and direction for all mice, then change them or turn gliding off for single apps.
- Side wheels and tilt wheels glide too, and holding <kbd>Shift</kbd> glides sideways with the main wheel.
- **Side Wheel Left Boost** makes up for a side wheel that is harder to turn to the left.
- If you used Mouse Glide, you can import its settings.

### Windows pointer acceleration

**Use Windows pointer acceleration** in the Pointer settings reproduces the "Enhance pointer precision" curve from Windows, with the same 1–20 speed scale, so the cursor moves alike on a Mac and a Windows PC. macOS applies the curve itself, so it adds no delay.

It needs macOS 14 or later. Diagonal movement comes out up to about 10% shorter than on Windows. [How to match the two computers](Documentation/Configuration.md#windows-pointer-acceleration)

### Problems that fix or show themselves

- If gliding stops working, the wheel goes back to normal scrolling. Glide says so with a notification and a dimmed menu bar icon, and picks up again when it can.
- After a crash, the app restarts itself and tells you. It stops trying after three crashes in ten minutes.

### Its own app and settings

- It has its own settings file, `~/Library/Application Support/linearmouseglide/linearmouse.json`, and never changes LinearMouse's. The format is the same, so to bring your LinearMouse settings along, copy its `linearmouse.json` there before you open the app for the first time.
- You can choose the app's language separately from the system's.
- LinearMouse's updater is turned off, so it can't replace this app with the original.

## Install

Quit LinearMouse and Mouse Glide first if you use them, so that your scrolling isn't changed twice.

1. Download the `.dmg` from the [latest release](https://github.com/j-tucc/LinearMouseGlide/releases), open it and drag **LinearMouse Glide** to Applications.
2. Open the app. macOS blocks it the first time, because it isn't notarized by Apple. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
3. Give it the permission it asks for, so it can control your mouse.

To update, quit LinearMouse Glide and do the same with the newer release. Your settings stay as they are.

---

*Everything below is from the original LinearMouse README. Its downloads, links and sponsors are for LinearMouse.*

<h1 align="center">
  <a href="https://linearmouse.app">
    <img src="logo.svg" alt="LinearMouse" width="128" height="128" />
    <br />
    LinearMouse
  </a>
</h1>

<p align="center">
  <a href="https://github.com/linearmouse/linearmouse/releases/latest"><img alt="GitHub release (latest SemVer)" src="https://img.shields.io/github/v/release/linearmouse/linearmouse?sort=semver"></a>
  <a href="https://github.com/linearmouse/linearmouse/releases/latest/download/LinearMouse.dmg"><img src="https://img.shields.io/github/downloads/linearmouse/linearmouse/total" alt="Downloads" /></a>
  <img src="https://img.shields.io/github/license/linearmouse/linearmouse" alt="MIT License" />
</p>

<p align="center">
The mouse and trackpad utility for Mac.
</p>

## Get started

[Download LinearMouse](https://github.com/linearmouse/linearmouse/releases/latest/download/LinearMouse.dmg) or visit [linearmouse.app](https://linearmouse.app) to learn more.

## Contribute

Bug reports and pull requests are welcome. See the [contributing guide](CONTRIBUTING.md) to get started.

## Help translate

Found a translation that could be better? Copy this prompt into your coding agent and add the language and what you'd like to fix:

```text
Fix the translation issues below in https://github.com/linearmouse/linearmouse.
Check where the text is used in the app, make the corrections, and open a pull request.

[Describe the language and translation issues here.]
```

Prefer a translation editor? You can also contribute through [Crowdin](https://crowdin.com/project/linearmouse).

## Sponsors

Thank you to everyone who supports LinearMouse.

You can support the project through [GitHub Sponsors](https://github.com/sponsors/linearmouse), [Open Collective](https://opencollective.com/linearmouse), or [Ko-fi](https://ko-fi.com/lujjjh).

## Credits

See [LinearMouse/ThirdPartyNotices](LinearMouse/ThirdPartyNotices) for the projects that LinearMouse builds on and their licenses.
