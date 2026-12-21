# The weekly sync post from the Solus forum, shown above the Solus updates.
sync_notes_enabled = get_variable('eopkg_enabled', false) and not get_option('sync_notes').disabled()
if get_option('sync_notes').enabled() and not sync_notes_enabled
  error('sync_notes needs the eopkg backend')
endif

if sync_notes_enabled
  libsync_notes = static_library('sync-notes', 'sync-notes.vala', 'register.vala',
    dependencies: [solussm_dep, json])
  sync_notes_dep = declare_dependency(link_with: libsync_notes,
    dependencies: [solussm_dep, json],
    include_directories: include_directories('.'))
  backend_deps += sync_notes_dep
  extension_registrars += 'SolusSM.register_sync_notes'

  test('sync-notes', executable('test-sync-notes', 'tests/test-sync-notes.vala', test_check,
       dependencies: [sync_notes_dep]),
       args: [files('tests/data/week-49.html')])
endif
