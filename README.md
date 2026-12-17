# Heft

Coming from KDE, I kept missing one feature on macOS: Meta + mouse. So I made it

Hold ⌘ and drag anywhere inside a window to move or resize it. There is no need to aim for the title bar or the edges.

| Shortcut | Action |
| --- | --- |
| ⌘ + left drag | Move the window |
| ⌘ + right drag | Resize the window from the nearest corner or edge |

The window is split into a 3×3 grid, and the cell you grab decides which corner or edge gets resized.

A ⌘ + click without dragging still reaches the app as usual. Windows in the background can be moved and resized without bringing them to the front.

## Requirements

- macOS 11 or later
- Xcode Command Line Tools (`xcode-select --install`)

## Installation

From the project directory, run:

```bash
git clone https://github.com/kielka/heft.git
chmod +x install.sh
bash install.sh
```

The script builds `Heft.app`, installs it in `/Applications` (replacing any previous version) and launches it.

Then enable Heft in `System Settings > Privacy & Security > Accessibility`.

To start it automatically, add Heft in **System Settings > General > Login Items**.

## Changing the key

Click the window icon in the menu bar and pick modifier key. Your choice is saved between launches.

Each build gets a new ad-hoc signature, so the script resets the Accessibility permission and you need to grant it again.

## Uninstalling

```bash
chmod +x remove.sh
./remove.sh
```

or if you want to be fancy

```bash
pkill -x Heft
tccutil reset Accessibility pl.local.Heft
rm -rf /Applications/Heft.app
defaults delete pl.local.Heft 2>/dev/null || true
```

If you never changed the key, the last command may report that there is nothing to delete. That's fine.