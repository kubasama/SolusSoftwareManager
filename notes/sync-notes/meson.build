# The weekly sync post from the Solus blog, shown above the updates on Solus.
sync_notes_json = dependency('json-glib-1.0', required: get_option('sync_notes'))
if not sync_notes_json.found()
  subdir_done()
endif

libsync_notes = static_library('sync-notes', 'sync-notes.vala', 'register.vala',
  dependencies: [solsm_dep, sync_notes_json])
sync_notes_dep = declare_dependency(link_with: libsync_notes,
  dependencies: [solsm_dep, sync_notes_json],
  include_directories: include_directories('.'))
notes_deps += sync_notes_dep
notes_registrars += 'SolSM.register_sync_notes'

test('sync-notes', executable('test-sync-notes', 'tests/test-sync-notes.vala', test_check,
     dependencies: [sync_notes_dep]),
     args: [files('tests/data/week-49.html')])
