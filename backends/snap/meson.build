# The Snap backend, using snapd's REST API on /run/snapd.socket. snapd handles authorization itself.
snap_json = dependency('json-glib-1.0', required: get_option('snap'))
snap_gio_unix = dependency('gio-unix-2.0', required: get_option('snap'))
snap_enabled = snap_json.found() and snap_gio_unix.found() and not get_option('snap').disabled()

if snap_enabled
  libsnap_backend = static_library('snap-backend',
    'snapd-client.vala', 'change-progress.vala', 'snap-backend.vala', 'register.vala',
    compat_vapis,
    dependencies: [solsm_dep, snap_json, snap_gio_unix],
  )
  snap_dep = declare_dependency(link_with: libsnap_backend,
    dependencies: [solsm_dep, snap_json, snap_gio_unix],
    include_directories: include_directories('.'))
  backend_deps += snap_dep
  backend_registrars += 'SolSM.Snap.register'
  backend_keywords += 'snap'

  # A fake snapd with installed snaps, a store, old revisions and changes.
  test('snap', executable('test-snap', 'tests/test-snap.vala', test_check, dependencies: [snap_dep]),
    args: [python.full_path(), meson.current_source_dir() / 'tests' / 'fake-snapd.py'],
    is_parallel: false)  # its fake snapd sometimes stalls when the machine is busy
endif
