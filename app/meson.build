gtk = dependency('gtk+-3.0', version: '>= 3.24', required: get_option('app'))
app_enabled = gtk.found()

if app_enabled
  gnome = import('gnome')
  app_resources = gnome.compile_resources('app-resources', 'icons/icons.gresource.xml',
    source_dir: 'icons', c_name: 'solus_sm_icons')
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
    'dialogs.vala',
    'list-page.vala',
    'installed-page.vala',
    'browse-page.vala',
    'maintenance-page.vala', 'history-view.vala', 'restart-marker.vala',
    'widgets.vala',
    'details-view.vala',
    'app-group.vala',
    'update-model.vala',
    'error-info.vala',
    'snapshot.vala',
    'firmware-page.vala',
    'sidebar.vala',
    'source-filter.vala',
    'gtk-compat.vapi'
  ) + [registrars_vala]
  app_vala_args = backend_vala_args + ['--vapidir=' + meson.project_source_root() / 'backends' / 'flatpak']
  executable('solus-sm', app_sources, app_resources,
    dependencies: [gtk, dependency('json-glib-1.0'), solussm_dep, dependency('gio-unix-2.0')] + backend_deps,
    vala_args: app_vala_args,
    install: true,
  )
  # Background update notifications, autostarted at login.
  notifier_sources = files('notifier.vala', 'backends.vala', 'settings.vala', 'update-model.vala',
                          'restart-marker.vala', 'snapshot.vala') + compat_vapis + [registrars_vala]
  executable('solus-sm-notifier', notifier_sources,
    dependencies: [dependency('json-glib-1.0'), solussm_dep, dependency('gio-unix-2.0')] + backend_deps,
    vala_args: app_vala_args,
    install: true,
  )
  notifier_mock = executable('solus-sm-notifier-mock', notifier_sources, mock_backends,
    dependencies: [dependency('json-glib-1.0'), solussm_dep, dependency('gio-unix-2.0')] + backend_deps,
    vala_args: app_vala_args + ['--define=MOCK_BACKENDS'],
  )
  fake_notifications = executable('fake-notifications', meson.project_source_root() / 'tests' / 'fake-notifications.vala',
    dependencies: [dependency('gio-2.0')])
  dbus_run_session = find_program('dbus-run-session', required: false)
  if dbus_run_session.found()
    # Suite 'session': needs a working D-Bus session and display, which a package build doesn't have.
    test('notifier', dbus_run_session, suite: 'session', args: ['--', python.full_path(),
      meson.project_source_root() / 'tests' / 'test-notifier.py', notifier_mock, fake_notifications])
  else
    test('notifier', python, suite: 'session', args: [meson.project_source_root() / 'tests' / 'test-notifier.py', notifier_mock])
  endif
  install_data(meson.project_source_root() / 'data' / 'org.solus_sm.SoftwareManager.Notifier.desktop',
    install_dir: get_option('autostart_dir') != '' ? get_option('autostart_dir')
                                                   : get_option('sysconfdir') / 'xdg' / 'autostart')

  # The app with fake data from tests/mocks.vala.
  mock_app = executable('solus-sm-mock', app_sources, app_resources, mock_backends,
    dependencies: [gtk, dependency('json-glib-1.0'), solussm_dep, dependency('gio-unix-2.0')] + backend_deps,
    vala_args: app_vala_args + ['--define=MOCK_BACKENDS'],
  )
  # Opens every page. Fails on any GTK critical.
  xvfb_run = find_program('xvfb-run', required: false)
  if xvfb_run.found()
    test('ui-smoke', xvfb_run, suite: 'session', args: ['-a', mock_app],
      env: ['SOLUS_SM_SMOKE=1', 'SOLUS_SM_SYNC_NOTES_FILE=' + meson.project_source_root() / 'backends' / 'sync-notes' / 'tests' / 'data' / 'sync-notes.json',
            'SOLUS_SM_SYNC_FEED_FILE=' + meson.project_source_root() / 'backends' / 'sync-notes' / 'tests' / 'data' / 'sync-notes.xml', 'G_DEBUG=fatal-criticals', 'NO_AT_BRIDGE=1',
            'XDG_CONFIG_HOME=' + meson.current_build_dir() / 'smoke-config'],
      timeout: 60)
  endif
  # Menu entry, AppStream data and the app icon.
  data_dir = meson.project_source_root() / 'data'
  install_data(data_dir / 'org.solus_sm.SoftwareManager.desktop',
    install_dir: get_option('datadir') / 'applications')
  # So the file manager knows Software opens .flatpak, .flatpakref and .eopkg files.
  gnome.post_install(update_desktop_database: true, update_mime_database: true)
  install_data(data_dir / 'org.solus_sm.SoftwareManager.metainfo.xml',
    install_dir: get_option('datadir') / 'metainfo')
  install_data(data_dir / 'icons' / 'org.solus_sm.SoftwareManager.svg',
    install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps')
endif
