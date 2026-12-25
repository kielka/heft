# Heft

Coming from KDE, I kept missing one feature on macOS: Meta + mouse. So I made it.

- **⌘ + left drag** moves a window and brings it to the front
- **⌘ + right drag** resizes it

Grab the window anywhere, you don't have to aim for the title bar or edges.

## Install

You need macOS 11+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/kielka/heft.git
cd heft
bash install.sh
```

Then allow Heft in **System Settings > Privacy & Security > Accessibility**. You have to do this again after every reinstall.

## Settings

Click the window icon in the menu bar and pick **Settings…** There you can change the key, turn off moving or resizing, pick apps Heft should ignore, and make Heft start at login (macOS 13+).

## Uninstall

```bash
bash remove.sh
```
