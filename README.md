# Workspaces for Denial

A small plugin for the [Denial](https://github.com/denialwm/denial) desktop,
from [Licorice Plugins](https://github.com/licorice-plugins). It adds a workspaces panel: see your workspaces, switch to one, add one, or
remove the last one when it is empty.

## Screenshots

<p align="center">
  <img src="docs/screenshots/settings.png" width="70%" alt="The Workspaces page, with a shortcut field for each action">
</p>

A real capture of the plugin page in [Desktop Settings for Denial](https://github.com/licorice-plugins/licorice_desktop_settings).

## Install

```sh
denial-plugins add https://github.com/licorice-plugins/licorice_workspaces.git && denial-plugins apply
```

To go back to what you had before: `denial-plugins undo`. To remove it:
`denial-plugins remove licorice_workspaces && denial-plugins apply`.

### If you had it as `denial_workspaces`

The package was renamed, so Denial sees a new plugin. Swap the two in one go;
your settings and shortcuts are kept:

```sh
denial-plugins remove denial_workspaces && denial-plugins add https://github.com/licorice-plugins/licorice_workspaces.git && denial-plugins apply
```

## What it does

- **A panel at the top right of the monitor.** One chip per workspace. The
  current workspace is filled, and a dot under the number marks a workspace
  with windows. Click a chip to switch to that workspace.
- **Add.** Adds one workspace, up to 9.
- **Remove last.** Removes the last workspace, and only when it has no windows
  on any monitor. It never goes below 2. When it can't remove, the panel says
  why and nothing changes.
- **All monitors.** The number of workspaces is one Denial setting, so adding
  or removing changes it on every monitor.
- **One thing at a time.** While a change is running, other presses are
  ignored, not queued. The panel shows the result once Denial reports the new
  number. Nothing is retried.

## How to use it

There are three actions:

| Action | What it does |
|---|---|
| Show or hide workspaces (`licorice_workspaces.toggle_panel`) | Opens or closes the panel on the monitor you are on. Changes nothing. |
| Add workspace (`licorice_workspaces.add`) | Adds one workspace and shows the result in the panel. |
| Remove last empty workspace (`licorice_workspaces.remove`) | Removes the last workspace if it is empty and shows the result in the panel. |

**There are no default shortcuts.** Set them in **Settings → Workspaces for Denial**:
type a shortcut, for example `Super+W`, and press Save. Leave a field empty
to remove that shortcut.

- A shortcut that is not valid or is already in use is refused. Nothing is
  saved and the panel says why.
- A saved shortcut goes into Denial's own shortcut list, so you also see it,
  and can change it, in **Settings → Shortcuts**.

To close the panel: **Esc**, the **X** button, or a click outside it.

## What it changes on your system

- **The number of workspaces** (Denial's workspace count setting), when you
  use Add or Remove last.
- **Its own settings**: the keys `licorice_workspaces.*` in the plugins section
  of Denial's settings. These hold the shortcuts typed in
  Settings → Workspaces for Denial.
- **Denial's shortcut list**, only for the shortcuts you set.

Removing the plugin does not change the number of workspaces back. To drop
its shortcuts too, empty the three fields in Settings → Workspaces for Denial before you
remove it.

## Trademarks

Licorice Plugins is not affiliated with the Denial project. Denial™ and the
Denial logo are trademarks of Doctor Logix. See the
[trademark policy](https://github.com/denialwm/denial/blob/main/TRADEMARKS.md).

## License

GPL-3.0-only. See [LICENSE](LICENSE).
