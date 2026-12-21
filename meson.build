project('solus-sm', 'vala', 'c', version: '0.2.0', meson_version: '>= 0.64')

glib = dependency('glib-2.0')
json_glib = dependency('json-glib-1.0')
gobject = dependency('gobject-2.0')
gio = dependency('gio-2.0')
python = find_program('python3')
fs = import('fs')

# Warnings that valac-generated C always triggers.
add_project_arguments(
  '-Wno-discarded-qualifiers',
  '-Wno-unused-but-set-variable',
  '-Wno-unused-variable',
  '-Wno-unused-function',
  '-Wno-unused-label',
  '-DGETTEXT_PACKAGE="' + meson.project_name() + '"',
  language: 'c')

# ---- core: no GTK, no package system ---------------------------------------
config_conf = configuration_data()
config_conf.set('VERSION', meson.project_version())
# Also in data/*.metainfo.xml, packaging/ and README.md.
config_conf.set('HOMEPAGE', 'https://github.com/kubasama/SolusSoftwareManager')
config_conf.set('GETTEXT_PACKAGE', meson.project_name())
config_conf.set('LOCALEDIR', get_option('prefix') / get_option('localedir'))
config_vala = configure_file(input: 'lib/config.vala.in', output: 'config.vala', configuration: config_conf)

# Bindings with exact const types, which avoid GCC 15 warnings in code that
# parses XML or spawns processes.
compat_vapis = files('lib/compat/markup.vapi', 'lib/compat/compat.vapi')

# Private to this project: linked into each program and not installed, so the
# package has no shared library (and no -devel package) to depend on.
libsolussm = static_library('solussm',
  'lib/types.vala',
  'lib/async.vala',
  'lib/xml-reader.vala',
  'lib/load-gate.vala',
  'lib/json-util.vala',
  'lib/appstream.vala',
  compat_vapis,
  'lib/backend.vala',
  'lib/transaction.vala',
  'lib/maintenance.vala',
  'lib/sources.vala',
  'lib/history.vala',
  'lib/update-notes.vala',
  'lib/registry.vala',
  config_vala,
  dependencies: [glib, gobject, gio, json_glib],
  vala_header: 'solussm.h',
  vala_vapi: 'solussm.vapi',
)
solussm_dep = declare_dependency(
  link_with: libsolussm,
  dependencies: [glib, gobject, gio, json_glib],
  include_directories: include_directories('.'),
)

mock_backends = files('tests/mocks.vala')
test_check = files('tests/check.vala')
mocks = mock_backends + files('tests/check.vala')
test('appstream', executable('test-appstream', 'tests/test-appstream.vala', test_check, dependencies: [solussm_dep]))
test('queue', executable('test-queue', 'tests/test-queue.vala', mocks, dependencies: [solussm_dep]))
test('registry', executable('test-registry', 'tests/test-registry.vala', mocks, dependencies: [solussm_dep]))
# App code without GTK, compiled with the mocks for tests.
test('update-model', executable('test-update-model', 'tests/test-update-model.vala', 'app/update-model.vala',
     'app/app-group.vala', 'app/source-kinds.vala', mocks, dependencies: [solussm_dep]))
test('error-info', executable('test-error-info', 'tests/test-error-info.vala', 'app/error-info.vala',
     mocks, dependencies: [solussm_dep]))
test('app-group', executable('test-app-group', 'tests/test-app-group.vala', 'app/app-group.vala', 'app/source-kinds.vala',
     'app/format.vala', 'app/update-model.vala',
     mocks, dependencies: [solussm_dep]))
test('operations', executable('test-operations', 'tests/test-operations.vala', 'app/operations.vala',
     'app/error-info.vala', 'app/format.vala', 'app/update-model.vala', 'app/app-group.vala', 'app/source-kinds.vala', mocks,
     dependencies: [solussm_dep]))
test('format', executable('test-format', 'tests/test-format.vala', 'app/format.vala', 'app/update-model.vala',
     'app/app-group.vala', 'app/source-kinds.vala', mocks, dependencies: [solussm_dep]))

# ---- package system modules --------------------------------------------------
# Every folder in backends/ with a meson.build is a backend (tools/list-backends.py),
# so a new one is a folder dropped in: nothing here or in the app names it. One
# that is built adds its dependency to backend_deps and its register function to
# backend_registrars (a package manager) or extension_registrars (something that
# attaches to another backend, as the Third Party recipes do to eopkg); the app
# calls them all (app/registrars.vala.in). A backend's tests/meson.build, if any,
# comes after all backends, so its tests can use the extensions too.
backend_deps = []
backend_registrars = []
extension_registrars = []
backend_dirs = run_command(python, files('tools/list-backends.py'), meson.current_source_dir() / 'backends',
                           check: true).stdout().strip().split('\n')
foreach d : backend_dirs
  subdir('backends' / d)
endforeach
foreach d : backend_dirs
  if fs.is_file('backends' / d / 'tests' / 'meson.build')
    subdir('backends' / d / 'tests')
  endif
endforeach

calls = []
foreach fn : backend_registrars + extension_registrars
  calls += '        @0@ (reg, root);'.format(fn)
endforeach
extension_calls = []
foreach fn : extension_registrars
  extension_calls += '        @0@ (reg, root);'.format(fn)
endforeach
registrars_vala = configure_file(input: 'app/registrars.vala.in', output: 'registrars.vala',
  configuration: {'REGISTRAR_CALLS': '\n'.join(calls), 'EXTENSION_CALLS': '\n'.join(extension_calls)})

# ---- front ends --------------------------------------------------------------
subdir('app')
subdir('po')

summary({'backends': ', '.join(backend_registrars), 'extensions': ', '.join(extension_registrars)},
        section: 'Backends')
summary({'GTK3 app': app_enabled}, section: 'Front ends')

# Validates the desktop file, if desktop-file-validate is installed.
desktop_validate = find_program('desktop-file-validate', required: false)
if desktop_validate.found()
  test('desktop-file', desktop_validate, args: [meson.project_source_root() / 'data' / 'org.solus_sm.SoftwareManager.desktop',
    meson.project_source_root() / 'data' / 'org.solus_sm.SoftwareManager.Notifier.desktop'])
endif
