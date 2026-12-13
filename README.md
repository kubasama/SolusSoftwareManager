# Software for Solus

A software manager and updater for [Solus](https://getsol.us), written in Vala and GTK3 for the Budgie desktop,
inspired by the old Solus Software Center.
It shows updates from the Solus repository, Flathub and the Snap Store in one list. It can also browse,
install and remove software.

**Not affiliated with or endorsed by the Solus team.**

> [!WARNING]
> This app is not fully tested. Most things should work out of the box, but some actions could break the
> system. Use it with caution.

![Browse](screenshots/browse.png)

![Installed](screenshots/installed.png)

## Features

- **Updates** from every source in one list, grouped by source. Solus updates are applied all together, as eopkg expects.
  The weekly sync notes from the Solus blog are shown above the list.
- **Browse and install** from the Solus repository, Flatpak remotes, the Snap Store and the Third Party recipes,
  with app pages, screenshots, versions and install dates.
- **Installed** software from all sources, sorted by name, size, install date or last update.
- **Package files**: opens `.eopkg`, `.flatpak` and `.flatpakref` files.
- **Firmware** updates through fwupd.
- **Maintenance**: cache cleanup, unused dependencies and runtimes, package checks and repair, rebuilding the
  package database, system triggers, boot manager update, and update history with roll back.
- **Sources**: eopkg repositories and Flatpak remotes, with their order and colors.
- **Background check** with a notification when updates are available.
- Translations: German, Spanish, French, Italian, Polish.

## Install

Download the `.eopkg` from the [latest release](https://github.com/kubasama/SolusSoftwareManager/releases/latest), then:

```sh
sudo eopkg it ~/Downloads/solus-sm-*.eopkg
```

The app is called **Software** in the menu (`solus-sm` from a terminal).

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

To try the interface on demo data without touching the system, run `./build/app/solus-sm-mock`.

## Package

`packaging/package.yml` is the Solus (ypkg) recipe.

`packaging/build-local.sh` builds a package from the source tree as it is, with no tag needed (ypkg on the host):

```sh
sudo eopkg it ypkg fakeroot
packaging/build-local.sh        # packaging/solus-sm-<version>-<release>-1-x86_64.eopkg
```

`packaging/release.sh` fills package.yml in for a tagged release and builds it with solbuild:

```sh
# once: build tools and packager details
sudo eopkg it solbuild && sudo solbuild init
mkdir -p ~/.config/solus && printf '[Packager]\nName=Your Name\nEmail=you@example.com\n' > ~/.config/solus/packager

# per release: version in meson.build + <release> in data/*.metainfo.xml, then
git tag v0.1.0 && git push origin main v0.1.0
packaging/release.sh            # builds packaging/solus-sm-<version>-<release>-1-x86_64.eopkg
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

## License

GPL-2.0-or-later. See [LICENSE](LICENSE).
