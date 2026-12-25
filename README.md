<h1 align="center">Sol Software Manager</h1>

<p align="center">
  A software manager and updater for <a href="https://getsol.us">Solus</a>, written in Vala and GTK3 for the Budgie desktop,
  inspired by the old Solus Software Center.<br>
  Updates from the Solus repository, Flathub and the Snap Store in one list, plus browsing, installing and removing software.
</p>

<p align="center"><strong>Not affiliated with or endorsed by the Solus team.</strong></p>

<p align="center">
  <img src="screenshots/updates.png" alt="Updates: the weekly Solus sync notes above the list of updates" width="900">
</p>

> [!WARNING]
> This app is not fully tested. Most things should work out of the box, but some actions could break the
> system. Use it with caution.

<table>
  <tr>
    <td width="50%"><img src="screenshots/browse.png" alt="Browsing for Firefox across the Solus repository, Flathub and the Snap Store"></td>
    <td width="50%"><img src="screenshots/installed.png" alt="Installed software, searched and sorted"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Browse</b> every source at once</sub></td>
    <td align="center"><sub><b>Installed</b> software from all sources</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="screenshots/update-groups.png" alt="Updates grouped by source: Solus and Flatpak"></td>
    <td width="50%"><img src="screenshots/progress.png" alt="Installing updates: download progress per step"></td>
  </tr>
  <tr>
    <td align="center"><sub><b>Updates</b> grouped by source</sub></td>
    <td align="center"><sub><b>Progress</b> step by step, with download sizes</sub></td>
  </tr>
</table>

## Features

- **Updates** from every source in one list, grouped by source. The weekly sync notes from the Solus blog are shown above the list.
- **Browse and install** from the Solus repository, Flatpak remotes, the Snap Store and the Third Party recipes,
  with app pages, screenshots, versions and install dates.
- **Installed** software from all sources, sorted by name, size, install date or last update.
- **Package files**: opens `.eopkg`, `.flatpak` and `.flatpakref` files.
- **Firmware** updates through fwupd.
- **Maintenance**: cache cleanup, unused dependencies and runtimes, package checks and repair, rebuilding the
  package database, system triggers, boot manager update, and update history with roll back.
- **Background check** with a notification when updates are available.

## Install

Download the `.eopkg` from the [latest release](https://github.com/kubasama/SolSoftwareManager/releases/latest), then:

```sh
sudo eopkg it ~/PathToDownload/sol-sm-*.eopkg
```

The app is called **Software Manager** in the menu (`sol-sm` from a terminal).

## Update

New versions are published on the [Releases](https://github.com/kubasama/SolSoftwareManager/releases) page.
To be notified, use **Watch → Custom → Releases** on this repository. Download the new `.eopkg` and install it
the same way; eopkg replaces the installed version and the settings are kept:

```sh
pkill -x sol-sm
sudo eopkg it ~/PathToDownload/sol-sm-*.eopkg
```

The background update check (`sol-sm-notifier`) switches to the new version by itself. It checks every 6 hours unless
Preferences say otherwise, starting 5 minutes after login.

### From Solus Software Manager (0.2.0 and older)

The project was called Solus Software Manager, and its package `solus-sm`. Installing `sol-sm` removes the old
package, and the settings, cached data and file associations move over on the first start:

```sh
pkill '^solus-sm'
sudo eopkg it ~/PathToDownload/sol-sm-*.eopkg
```

Pin the app again if it was pinned to a panel. Background checks start again at the next login.

## Uninstall

```sh
sudo eopkg rm sol-sm
```

Settings stay in `~/.config/sol-sm` and cached data in `~/.cache/sol-sm`; delete those folders to remove them too.

## Build from source

```sh
sudo eopkg it -c system.devel
sudo eopkg it vala libgtk-3-devel libjson-glib-devel flatpak-devel
meson setup build --prefix=/usr
ninja -C build
meson test -C build
sudo ninja -C build install
```

Tests in the `session` suite (helper, notifier, UI smoke test) need a normal user session with D-Bus and a
display; `meson test -C build --no-suite session` skips them, as the package build does.

Optional parts are switched with Meson options (`meson configure build` lists them): `eopkg`, `third_party`,
`flatpak`, `snap`, `firmware`, `sync_notes`, `app`. Each one is `auto` by default.

To try the interface on demo data without touching the system, run `./build/app/sol-sm-mock`.

## Package

`packaging/package.yml` is the Solus (ypkg) recipe.

`packaging/build-local.sh` builds a package from the source tree as it is, with no tag needed (ypkg on the host):

```sh
sudo eopkg it ypkg fakeroot
packaging/build-local.sh        # packaging/sol-sm-<version>-<release>-1-x86_64.eopkg
```

`packaging/release.sh` fills package.yml in for a tagged release and builds it with solbuild:

```sh
# once: build tools and packager details
sudo eopkg it solbuild && sudo solbuild init
mkdir -p ~/.config/solus && printf '[Packager]\nName=Your Name\nEmail=you@example.com\n' > ~/.config/solus/packager

# per release: version in meson.build + <release> in data/*.metainfo.xml, then
git tag v0.1.0 && git push origin main v0.1.0
packaging/release.sh            # builds packaging/sol-sm-<version>-<release>-1-x86_64.eopkg
packaging/release.sh --publish  # also creates the GitHub release and attaches the .eopkg (needs gh)
```

## Other projects

> **Check out my other Budgie / Solus projects:**
> - [Budgie Extended Clock](https://github.com/kubasama/budgie-extended-clock): a panel clock with calendar, sun times,
>   world clocks, alarms and timers, plus a desktop clock in Raven.
> - [Budgie Screenshot Applet](https://github.com/kubasama/budgie-screenshot-applet-wl): the classic screenshot panel
>   applet for Budgie on Wayland.
> - [Budgie Classic Alt-Tab Switcher](https://github.com/kubasama/budgie-classic-alttab-switcher): the classic icon-grid
>   Alt+Tab switcher for Budgie on Wayland.

## Other distributions

The app is made for Solus first, but its own code depends on no distribution. Everything specific comes from modules, and
the build picks up every module folder on its own:

- `backends/`: package managers. Another distribution adds its own folder and builds with `-Deopkg=disabled`, which also
  leaves out the Third Party recipes, a plugin inside `backends/eopkg`.
- `notes/`: news on the Updates page, such as the weekly Solus sync notes. They know no package manager and appear only on
  the distribution they are for.
- `pages/`: views of their own in the sidebar, for example a distribution upgrade. None is built for Solus.

No module depends on another. To start:

- `backends/example` is a complete package manager for a made-up distribution, kept in JSON files. Its README lists every
  hook and where the app uses it. It is built only with `-Dexamples=true`.
- `notes/example-notes` is the same for news. `notes/README.md` describes the contract.
- `pages/example-upgrade` is the same for a page, described in `pages/README.md`.
- `backends/eopkg` is the real thing for Solus: a root helper behind polkit, and its package database read directly.

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).
