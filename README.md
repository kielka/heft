# Heft

Coming from KDE, I kept missing one feature on macOS: Meta + mouse. So here it is

![Moving and resizing windows with Heft](assets/demo.gif)

- **⌘ + left drag** moves a window
- **⌘ + right drag** resizes it

Both bring the window to the front.

Press **Esc** while dragging to put the window back.

Grab the window anywhere, you don't have to aim for the title bar or edges.

You can also move windows **without clicking**. Turn it on in the settings, then hold the keys (for example ⌃⌥) and just move the cursor. Scroll up and down to change the height, left and right to change the width, or add ⇧ to resize from the nearest corner. Great on a trackpad.

## Install

You need macOS 11+ and Xcode Command Line Tools (`xcode-select --install`).

With [Homebrew](https://brew.sh):

```bash
brew tap kielka/heft https://github.com/kielka/heft.git
brew install kielka/heft/heft
heft install
```

Or without it:

```bash
git clone https://github.com/kielka/heft.git
cd heft
bash install.sh
```

Heft shows you the rest on the first launch: how to allow it in **System Settings > Privacy & Security > Accessibility** and how to use it. You only do this once, updates keep the permission.

To update, run `brew upgrade heft` and `heft install`, or `git pull` and `bash install.sh`.

## Settings

Click the arrow icon in the menu bar and pick **Settings…** Every option has an ⓘ that explains it. There you can change the key, turn off moving or resizing, pick apps Heft should ignore, hide the menu bar icon, and make Heft start at login (macOS 13+).

If you hide the icon, open Heft again to get back to the settings.

**Pause** in the same menu turns Heft off until you resume it.

## Uninstall

```bash
bash remove.sh
```

With Homebrew: `heft remove`, then `brew uninstall heft`.

## License

[MIT](LICENSE)
