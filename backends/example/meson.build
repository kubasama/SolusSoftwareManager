# Example OS: a complete package manager for a made-up distribution, kept in
# JSON files, so it changes nothing on the system. A template for backends of
# other distributions, built only with -Dexamples=true. See README.md.
if not get_option('examples')
  subdir_done()
endif

example_json = dependency('json-glib-1.0')
example_repo_dir = get_option('prefix') / get_option('datadir') / 'sol-sm' / 'example'
example_conf = configuration_data()
example_conf.set('REPO_DIR', example_repo_dir)
example_config = configure_file(input: 'example-config.vala.in', output: 'example-config.vala',
  configuration: example_conf)

libexample_backend = static_library('example-backend',
  'example-store.vala', 'example-backend.vala', 'example-tasks.vala', 'register.vala', example_config,
  dependencies: [solsm_dep, example_json])
example_dep = declare_dependency(link_with: libexample_backend,
  dependencies: [solsm_dep, example_json],
  include_directories: include_directories('.'))
backend_deps += example_dep
backend_registrars += 'SolSM.Example.register'
backend_mime_types += ['application/x-example-package']
install_data('data/main.json', 'data/extras.json', install_dir: example_repo_dir)

test('example', executable('test-example', 'tests/test-example.vala', test_check, dependencies: [example_dep]),
  args: [meson.current_source_dir() / 'data'])
