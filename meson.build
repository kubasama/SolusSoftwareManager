project('sol-sm', 'vala', 'c', version: '0.3.0', meson_version: '>= 0.64')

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
config_conf.set('HOMEPAGE', 'https://github.com/kubasama/SolSoftwareManager')
config_conf.set('GETTEXT_PACKAGE', meson.project_name())
config_conf.set('LOCALEDIR', get_option('prefix') / get_option('localedir'))
config_vala = configure_file(input: 'lib/config.vala.in', output: 'config.vala', configuration: config_conf)

# Bindings with exact const types, which avoid GCC 15 warnings in code that
# parses XML or spawns processes.
compat_vapis = files('lib/compat/markup.vapi', 'lib/compat/compat.vapi')

# Private to this project: linked into each program and not installed, so the
# package has no shared library (and no -devel package) to depend on.
libsolsm = static_library('solsm',
  'lib/types.vala',
  'lib/async.vala',
  'lib/command.vala',
  'lib/web.vala',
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
  'lib/notes.vala',
  'lib/registry.vala',
  config_vala,
  dependencies: [glib, gobject, gio, json_glib],
  vala_header: 'solsm.h',
  vala_vapi: 'solsm.vapi',
)
solsm_dep = declare_dependency(
  link_with: libsolsm,
  dependencies: [glib, gobject, gio, json_glib],
  include_directories: include_directories('.'),
)

# ---- the contract of page modules, which needs GTK ----------------------------
gtk = dependency('gtk+-3.0', version: '>= 3.24', required: get_option('app'))
app_enabled = gtk.found()
if app_enabled
  solsm_gtk_dep = declare_dependency(
    link_with: static_library('solsm-gtk', 'lib/gtk/pages.vala', dependencies: [solsm_dep, gtk]),
    dependencies: [solsm_dep, gtk], include_directories: include_directories('.'))
endif

mock_backends = files('tests/mocks.vala')
test_check = files('tests/check.vala')
mocks = mock_backends + files('tests/check.vala')
test('appstream', executable('test-appstream', 'tests/test-appstream.vala', test_check, dependencies: [solsm_dep]))
test('queue', executable('test-queue', 'tests/test-queue.vala', mocks, dependencies: [solsm_dep]))
test('registry', executable('test-registry', 'tests/test-registry.vala', mocks, dependencies: [solsm_dep]))
# App code without GTK, compiled with the mocks for tests.
test('update-model', executable('test-update-model', 'tests/test-update-model.vala', 'app/update-model.vala',
     'app/app-group.vala', 'app/source-kinds.vala', mocks, dependencies: [solsm_dep]))
test('error-info', executable('test-error-info', 'tests/test-error-info.vala', 'app/error-info.vala',
     mocks, dependencies: [solsm_dep]))
test('app-group', executable('test-app-group', 'tests/test-app-group.vala', 'app/app-group.vala', 'app/source-kinds.vala',
     'app/format.vala', 'app/update-model.vala',
     mocks, dependencies: [solsm_dep]))
test('operations', executable('test-operations', 'tests/test-operations.vala', 'app/operations.vala',
     'app/error-info.vala', 'app/format.vala', 'app/update-model.vala', 'app/app-group.vala', 'app/source-kinds.vala', mocks,
     dependencies: [solsm_dep]))
test('old-name', executable('test-old-name', 'tests/test-old-name.vala', 'app/old-name.vala', test_check,
     dependencies: [solsm_dep]))
test('power', executable('test-power', 'tests/test-power.vala', 'app/power.vala', test_check, dependencies: [solsm_dep]))
test('program-file', executable('test-program-file', 'tests/test-program-file.vala', 'app/program-file.vala', test_check,
     dependencies: [solsm_dep, meson.get_compiler('vala').find_library('posix')]))
test('command', executable('test-command', 'tests/test-command.vala', test_check, dependencies: [solsm_dep]))
test('image-cache', executable('test-image-cache', 'tests/test-image-cache.vala', 'app/image-cache.vala', test_check,
     dependencies: [solsm_dep, meson.get_compiler('vala').find_library('posix')]))
test('format', executable('test-format', 'tests/test-format.vala', 'app/format.vala', 'app/update-model.vala',
     'app/app-group.vala', 'app/source-kinds.vala', mocks, dependencies: [solsm_dep]))

# ---- modules ------------------------------------------------------------------
# Three kinds, all found by folder (tools/list-modules.py), so a new one is a
# folder with a meson.build dropped in: nothing here or in the app names it.
# None depends on another.
#
#   backends/  package managers. Each adds its dependency to backend_deps and its
#              register function to backend_registrars.
#   notes/     news for the Updates page (lib/notes.vala). Each adds its
#              dependency to notes_deps and its register function to notes_registrars.
#
#   pages/     views of their own in the sidebar (lib/gtk/pages.vala). Each adds its
#              dependency to page_deps and its register function to page_registrars.
#
# The app calls the register functions (app/registrars.vala.in, app/page-registrars.vala.in). A module's
# tests/meson.build, if any, is added for it.
backend_deps = []
backend_registrars = []
# What valac needs to build the app with a backend, such as the folder of a vapi of its own.
backend_vala_args = []
notes_deps = []
notes_registrars = []
page_deps = []
page_registrars = []
# For the app's menu entry: the file types a backend opens (its FileProvider) and search words.
backend_mime_types = []
backend_keywords = []
foreach kind : ['backends', 'notes'] + (app_enabled ? ['pages'] : [])
  dirs = run_command(python, files('tools/list-modules.py'), meson.current_source_dir() / kind,
                     check: true).stdout().strip().split('\n')
  foreach d : dirs
    subdir(kind / d)
    if fs.is_file(kind / d / 'tests' / 'meson.build')
      subdir(kind / d / 'tests')
    endif
  endforeach
endforeach

backend_calls = []
foreach fn : backend_registrars
  backend_calls += '        @0@ (reg, root);'.format(fn)
endforeach
notes_calls = []
foreach fn : notes_registrars
  notes_calls += '        @0@ (reg);'.format(fn)
endforeach
registrars_vala = configure_file(input: 'app/registrars.vala.in', output: 'registrars.vala',
  configuration: {'BACKEND_CALLS': '\n'.join(backend_calls), 'NOTES_CALLS': '\n'.join(notes_calls)})

page_calls = []
foreach fn : page_registrars
  page_calls += '        @0@ (reg);'.format(fn)
endforeach
page_registrars_vala = configure_file(input: 'app/page-registrars.vala.in', output: 'page-registrars.vala',
  configuration: {'PAGE_CALLS': '\n'.join(page_calls)})

# ---- front ends --------------------------------------------------------------
subdir('app')
subdir('po')

summary({'backends': ', '.join(backend_registrars), 'notes': ', '.join(notes_registrars),
         'pages': ', '.join(page_registrars)},
        section: 'Modules')
summary({'GTK3 app': app_enabled}, section: 'Front ends')

# Validates the desktop file, if desktop-file-validate is installed.
desktop_validate = find_program('desktop-file-validate', required: false)
if desktop_validate.found()
  test('desktop-file', desktop_validate, args: (app_enabled ? [desktop_file] : []) + [
    meson.project_source_root() / 'data' / 'io.github.kubasama.SolSoftwareManager.Notifier.desktop'])
endif
