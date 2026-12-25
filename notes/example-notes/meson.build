# Release notes of Example OS above its updates: a template for a
# distribution's own notes, like notes/sync-notes for Solus. Built only with
# -Dexamples=true.
if not get_option('examples')
  subdir_done()
endif

example_notes_dir = get_option('prefix') / get_option('datadir') / 'sol-sm' / 'example-notes'
example_notes_conf = configuration_data()
example_notes_conf.set('NOTES_FILE', example_notes_dir / 'notes.json')
example_notes_config = configure_file(input: 'example-notes-config.vala.in', output: 'example-notes-config.vala',
  configuration: example_notes_conf)

example_notes_json = dependency('json-glib-1.0')
libexample_notes = static_library('example-notes', 'example-notes.vala', 'register.vala', example_notes_config,
  dependencies: [solsm_dep, example_notes_json])
example_notes_dep = declare_dependency(link_with: libexample_notes, dependencies: [solsm_dep, example_notes_json],
  include_directories: include_directories('.'))
notes_deps += example_notes_dep
notes_registrars += 'SolSM.ExampleNotes.register'
install_data('data/notes.json', install_dir: example_notes_dir)

test('example-notes', executable('test-example-notes', 'tests/test-example-notes.vala', test_check,
     dependencies: [example_notes_dep]),
     args: [meson.current_source_dir() / 'data' / 'notes.json'])
