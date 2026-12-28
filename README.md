# Heft

Coming from KDE, I kept missing one feature on macOS: Meta + mouse. So here it is

![Moving and resizing windows with Heft](assets/demo.gif)

- **⌘ + left drag** moves a window
- **⌘ + right drag** resizes it

Both bring the window to the front.

Press **Esc** while dragging to put the window back.

Grab the window anywhere, you don't have to aim for the title bar or edges.

## On a trackpad

Works great on a MacBook, you don't even have to click. Turn on **Without clicking** in the settings, then hold the keys (for example ⌥⌘) and:

- **move the cursor** to move the window
- **scroll** up and down to change the height, left and right to change the width

![Moving and resizing windows without clicking](assets/demo-trackpad.gif)

You can also add ⇧ and move the cursor to resize from the nearest corner.

## With the numpad

Pick the keys for **Numpad** in the settings, hold them and press a number to move the active window: **8** up, **2** down, **4** left, **6** right, **7 9 1 3** diagonally. One press is a small step, hold the number to keep moving.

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
