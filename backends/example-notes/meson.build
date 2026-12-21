# Release notes of Example OS above its updates: a template for a
# distribution's own notes, like backends/sync-notes for Solus. Built only
# with -Dexamples=true, after backends/example (see the file `extends`).
if not get_option('examples')
  subdir_done()
endif

example_notes_conf = configuration_data()
example_notes_conf.set('NOTES_FILE', example_repo_dir / 'notes.json')
example_notes_config = configure_file(input: 'example-notes-config.vala.in', output: 'example-notes-config.vala',
  configuration: example_notes_conf)

libexample_notes = static_library('example-notes', 'example-notes.vala', 'register.vala', example_notes_config,
  dependencies: [example_dep])
example_notes_dep = declare_dependency(link_with: libexample_notes, dependencies: [example_dep],
  include_directories: include_directories('.'))
backend_deps += example_notes_dep
extension_registrars += 'SolusSM.ExampleNotes.register'
install_data('data/notes.json', install_dir: example_repo_dir)

test('example-notes', executable('test-example-notes', 'tests/test-example-notes.vala', test_check,
     dependencies: [example_notes_dep]),
     args: [meson.current_source_dir() / 'data' / 'notes.json'])
