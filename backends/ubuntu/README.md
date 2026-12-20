# Ubuntu backend (`ubuntu`)

apt and dpkg for Ubuntu and what is built on it (Budgie, Kubuntu, Mint, Pop!_OS, ...). The id is
`ubuntu`, not `debian`: it assumes Ubuntu's archive layout.

## What a package says about where it comes from

| Badge (`origin`)        | Meaning                                            |
|-------------------------|----------------------------------------------------|
| `main` `restricted` `universe` `multiverse` | Ubuntu archive component       |
| `esm-apps` `esm-infra`  | Ubuntu Pro archives (not tested, no subscription)   |
| `ppa:owner/name`        | Launchpad PPA                                       |
| a repository's label    | any other apt repository                            |
| `local`                 | installed, in no source (`dpkg -i`, source removed) |

The tooltip (`origin_detail`) adds the pocket (`security updates`, `backports`, ...). Updates from a
PPA get their own group on the Updates page. A PPA that ships a newer version of an archive package
wins, exactly as in apt, and the badge says so. Installing from a PPA, or from `restricted` or
`multiverse`, adds a note to the confirmation dialog. `Origin:` is written by whoever runs a
repository, so these labels inform the user and are not a security boundary; apt's signature
check is.

## Two helpers

* `helper/ubuntu-sm-query` runs as the user, one process per session (`serve`). python-apt answers
  for apt, so candidates, pins and phased updates match `apt`. It never gets privileges.
* `helper/ubuntu-sm-helper` runs as root through `pkexec`.

## Privilege model

* Every run asks for an administrator's password: the policy has `auth_admin` for all cases, no
  `auth_admin_keep`, no `yes`, and no separate action for refreshing the lists.
* The path is pinned by polkit. The request is JSON on stdin and only names, validated against
  Debian's package name rule. No shell, no `apt-get`, no options from the caller.
* The plan the user confirmed travels as `expect`. The helper resolves again and stops with
  `plan_changed` before touching anything if the result differs.
* dpkg runs non-interactive (`--force-confdef --force-confold`): an administrator's edited
  configuration file is kept and the package's copy is saved as `.dpkg-dist`.
* apt's signature checks are never relaxed.
* It refuses to change anything unless it is root. `--pretend` (resolve and report only) works for
  anyone, and the test hooks are ignored when running as root.

### Wayland

The helper is headless, so nothing of the user's session is passed on and none is needed. pkexec
gives its program a minimal environment on purpose; `WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR` are not
kept, and `allow_gui` (which keeps `DISPLAY` and `XAUTHORITY`) is discouraged by polkit and not
used. The usual workaround, `pkexec env WAYLAND_DISPLAY=... prog`, authorizes `/usr/bin/env`,
which then runs any command as root. The password dialog is drawn by the session's polkit agent,
which polkit finds through the login session. The helper replaces its own environment with a fixed
list, which `test-helper.py` and `test-ubuntu.vala` check with a hostile one.

## Tests

`meson test -C build --suite session`, as a normal user (they skip as root): `ubuntu-helper`
attacks the helper in `--pretend`; `ubuntu-backend` drives the backend against a made-up system
(`tests/gen-fixture.py`): the four components, security pocket, a PPA, local packages, snap stubs.
`SM_APT_CONFIG` and friends point the helpers at it, and are ignored as root.

Checked by hand as root through a real pkexec with real dpkg: install, upgrade over a modified
configuration file, removal, stale plan, held lock, a user nobody authorized.

## Not done

* Changing sources (add/remove/enable PPAs and components): listing only. Adding a PPA runs code
  as root from a third party, so it needs its own always-ask action.
* AppStream data (icons, screenshots, categories); desktop files come from dpkg's file list.
* `.deb` files, reinstall, history, maintenance tasks (autoremove, clean).
* Cancelling once started: pkexec can't be signalled by the user, and a half-done dpkg is worse.
* Snap stubs (`firefox`, `chromium`) are flagged in the tooltip; they could be hidden in favour of
  the Snap backend's entry.
