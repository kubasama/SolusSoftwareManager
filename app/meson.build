math = meson.get_compiler('c').find_library('m', required: false)
posix = meson.get_compiler('vala').find_library('posix')
if app_enabled
  # Everything the app itself uses, so it builds with any choice of modules.
  app_deps = [solsm_gtk_dep, math, posix, dependency('json-glib-1.0'), dependency('gio-unix-2.0')]
  # The notifier: without GTK.
  notifier_deps = [solsm_dep, posix, dependency('json-glib-1.0'), dependency('gio-unix-2.0')]
  gnome = import('gnome')
  app_resources = gnome.compile_resources('app-resources', 'icons/icons.gresource.xml',
    source_dir: 'icons', c_name: 'sol_sm_icons')
  app_sources = files(
    'main.vala',
    'backends.vala',
    'util.vala',
    'format.vala',
    'operations.vala',
    'page-host.vala',
    'history-model.vala',
    'window.vala',
    'updates-page.vala',
    'plan-dialog.vala',
    'progress-view.vala',
    'settings.vala',
    'old-name.vala',
    'dialogs.vala',
    'list-page.vala',
    'installed-page.vala',
    'browse-page.vala',
    'maintenance-page.vala', 'history-view.vala', 'restart-marker.vala',
    'widgets.vala',
    'power.vala',
    'program-file.vala',
    'page-modules.vala',
    'image-cache.vala',
    'details-view.vala',
    'app-group.vala',
    'source-kinds.vala',
    'update-model.vala',
    'error-info.vala',
    'snapshot.vala',
    'firmware-page.vala',
    'sidebar.vala',
    'source-filter.vala',
    'gtk-compat.vapi'
  ) + [registrars_vala, page_registrars_vala]
  app_vala_args = backend_vala_args
  executable('sol-sm', app_sources, app_resources,
    dependencies: app_deps + page_deps + backend_deps + notes_deps,
    vala_args: app_vala_args,
    install: true,
  )
  # Background update notifications, autostarted at login.
  notifier_sources = files('notifier.vala', 'backends.vala', 'settings.vala', 'source-kinds.vala', 'update-model.vala',
                          'restart-marker.vala', 'snapshot.vala', 'old-name.vala', 'program-file.vala') + compat_vapis + [registrars_vala]
  executable('sol-sm-notifier', notifier_sources,
    dependencies: notifier_deps + backend_deps + notes_deps,
    vala_args: app_vala_args,
    install: true,
  )
  notifier_mock = executable('sol-sm-notifier-mock', notifier_sources, mock_backends,
    dependencies: notifier_deps + backend_deps + notes_deps,
    vala_args: app_vala_args + ['--define=MOCK_BACKENDS'],
  )
  fake_notifications = executable('fake-notifications', meson.project_source_root() / 'tests' / 'fake-notifications.vala',
    dependencies: [dependency('gio-2.0')])
  dbus_run_session = find_program('dbus-run-session', required: false)
  if dbus_run_session.found()
    # Suite 'session': needs a working D-Bus session and display, which a package build doesn't have.
    test('notifier', dbus_run_session, suite: 'session', args: ['--', python.full_path(),
      meson.project_source_root() / 'tests' / 'test-notifier.py', notifier_mock, fake_notifications],
      timeout: 120)   # about 25 s: it runs the notifier several times
  else
    test('notifier', python, suite: 'session', args: [meson.project_source_root() / 'tests' / 'test-notifier.py', notifier_mock])
  endif
  install_data(meson.project_source_root() / 'data' / 'io.github.kubasama.SolSoftwareManager.Notifier.desktop',
    install_dir: get_option('autostart_dir') != '' ? get_option('autostart_dir')
                                                   : get_option('sysconfdir') / 'xdg' / 'autostart')

  # The app with fake data from tests/mocks.vala.
  mock_app = executable('sol-sm-mock', app_sources, app_resources, mock_backends,
    dependencies: app_deps + page_deps + backend_deps + notes_deps,
    vala_args: app_vala_args + ['--define=MOCK_BACKENDS'],
  )
  # Opens every page. Fails on any GTK critical.
  xvfb_run = find_program('xvfb-run', required: false)
  if xvfb_run.found()
    smoke_env = environment(['SOL_SM_SMOKE=1', 'SOL_SM_SYNC_NOTES_FILE=' + meson.project_source_root() / 'notes' / 'sync-notes' / 'tests' / 'data' / 'sync-notes.json',
            'SOL_SM_SYNC_FEED_FILE=' + meson.project_source_root() / 'notes' / 'sync-notes' / 'tests' / 'data' / 'sync-notes.xml', 'G_DEBUG=fatal-criticals', 'NO_AT_BRIDGE=1',
            'XDG_CONFIG_HOME=' + meson.current_build_dir() / 'smoke-config',
            'XDG_CACHE_HOME=' + meson.current_build_dir() / 'smoke-cache'])
    # A desktop file for the demo app, which Preferences needs for its file type switches.
    smoke_env.prepend('XDG_DATA_DIRS', meson.project_source_root() / 'tests' / 'smoke-data', '/usr/local/share', '/usr/share')
    test('ui-smoke', xvfb_run, suite: 'session', args: ['-a', mock_app], env: smoke_env,
      timeout: 60)
  endif
  # Menu entry, AppStream data and the app icon.
  data_dir = meson.project_source_root() / 'data'
  desktop_file = configure_file(input: data_dir / 'io.github.kubasama.SolSoftwareManager.desktop.in',
    output: 'io.github.kubasama.SolSoftwareManager.desktop',
    configuration: {
      'KEYWORDS': backend_keywords.length() > 0 ? ';'.join(backend_keywords) + ';' : '',
      'MIME_TYPES': backend_mime_types.length() > 0 ? '# Package files, to install them.\nMimeType=' + ';'.join(backend_mime_types) + ';' : '',
    },
    install_dir: get_option('datadir') / 'applications')
  # So the file manager knows which files the app opens.
  gnome.post_install(update_desktop_database: true, update_mime_database: true)
  install_data(data_dir / 'io.github.kubasama.SolSoftwareManager.metainfo.xml',
    install_dir: get_option('datadir') / 'metainfo')
  install_data(data_dir / 'icons' / 'io.github.kubasama.SolSoftwareManager.svg',
    install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps')
endif
