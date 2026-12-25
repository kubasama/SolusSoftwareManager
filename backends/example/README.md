# Example OS backend

A complete package manager for Example OS, a made-up distribution. It keeps its repository and installed packages in JSON files, so it changes nothing on the system. It is a template: a backend for a real distribution can start as a copy of this folder, with the JSON files replaced by calls to its package manager.

It is built only with `-Dexamples=true`, and only registers when no other system package manager did, so build it with the Solus backends switched off:

```
meson setup build-example -Deopkg=disabled -Dexamples=true
ninja -C build-example && meson test -C build-example example example-notes
SOL_SM_EXAMPLE_REPO=$PWD/backends/example/data \
SOL_SM_EXAMPLE_NOTES=$PWD/notes/example-notes/data/notes.json build-example/app/sol-sm
```

Its state goes to `~/.local/share/sol-sm/example/`. Delete that folder to start over.

## Files

| File | What it does |
| --- | --- |
| `meson.build` | Builds the folder and adds `SolSM.Example.register` to `backend_registrars`, its file types to `backend_mime_types` for the menu entry, and search words to `backend_keywords` if it has any. The build finds every folder in `backends/` that has a `meson.build`. |
| `register.vala` | Creates the backend at start and adds it to the registry. |
| `example-backend.vala` | The backend: every interface the app uses. |
| `example-store.vala` | The JSON files a real backend would get from its package manager. |
| `example-tasks.vala` | Tasks on the Maintenance page. |
| `data/` | The repository (`main.json`) and an optional catalog (`extras.json`). |
| `tests/` | The backend's own test. Tests of a backend live in its folder. |

## What the app asks of a backend

| Part of the app | Hook | In the example |
| --- | --- | --- |
| Updates, Browse, Installed | `Backend`: `load`, `refresh`, `list_installed`, `list_updates`, `search`, `get_details` | `package_of` turns a repository entry and its installed state into a `Package` |
| Installing, updating, removing | `plan` (dependencies, sizes, warnings) and `execute` (progress through a `ProgressSink`) | Dependencies, packages that are no longer needed, warnings about Extras, simulated downloads |
| Updates page groups | `update_groups`, `Package.update_group` | The repository is updated all together; Extras form their own group |
| Preferences → Sources, filters, badges | `source_options`, `Package.source_key`, `Package.origin_detail` | The repository (always on), local packages, and the Extras catalog with a warning and a link; the badge's tooltip names the repository file |
| Optional catalogs | `optional_catalogs`, `set_catalog_enabled` | Extras, searched only while switched on |
| How it behaves | `updates_all_or_nothing`, `installs_need_current_system`, `can_remove`, `can_be_disabled`, `can_refresh_silently`, `plan_steps` | Updates all together; the rest keeps its defaults |
| Naming the distribution | `display_name`, `short_name`, `tool_name`, `updates_note`, `obsolete_note` | "Example OS", "example-pm" |
| About page | `about_lines` | A line and a link |
| More to change than was confirmed | `BackendError.PLAN_CHANGED`: `execute` changes nothing, completes the plan and adds an `ALSO_NEEDED` warning; the app shows it again | Not simulated, see the eopkg backend |
| Something the backend doesn't know | `BackendError.UNSURE`, with a message | Not simulated |
| The orange bar above the pages | `notices` | None. eopkg warns about versions it wasn't tested with |
| Another package manager running | `is_busy`, `busy_message`, `BackendError.LOCKED` | A lock file with the owner's process id |
| Sources dialog | `SourceProvider` | Repository files with priorities; the main one can't be removed |
| Maintenance page | `MaintenanceProvider` | Clear the download cache; find retired packages |
| History and rolling back | `HistoryProvider` | Old versions come back from the download cache |
| Opening package files | `FileProvider`; `Package.file_build` says how the file compares to what is installed | `.expkg` files, installed as local packages |
| Facts and warnings only it has | `PackageDetails.add_own_fact`, `WarningKind.OWN_TEXT` | None, see `tests/drop-in` |
| A library with a vapi of its own | `backend_vala_args` in `meson.build` | None. Flatpak has one |

`tests/drop-in` is the smallest backend possible. `tools/check-builds.sh` drops it into a copy of the source and builds, so a new package manager needs no change outside its folder.

The app never asks which distribution it runs on. Whatever is specific to one comes from its backends, so another distribution changes only `backends/`, `notes/` and `pages/`, and its own packaging and descriptions (`packaging/`, `data/`).

News on the Updates page is not a backend's business: see `notes/README.md`. A view of its own in the sidebar isn't either: see `pages/README.md`.
