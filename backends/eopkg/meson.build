# The eopkg backend. Reads /var/lib/eopkg directly and makes changes through
# the root helper, which uses eopkg's Python API.
json = dependency('json-glib-1.0', required: get_option('eopkg'))
posix = meson.get_compiler('vala').find_library('posix', required: get_option('eopkg'))
eopkg_enabled = json.found() and posix.found() and python.found() and not get_option('eopkg').disabled()

if get_option('third_party').enabled() and not eopkg_enabled
  error('third_party needs the eopkg backend')
endif

if eopkg_enabled
  helper_dir = get_option('prefix') / get_option('libexecdir') / 'sol-sm'
  helper_path = helper_dir / 'sol-sm-helper'
  refresh_path = helper_dir / 'sol-sm-refresh'
  trust_path = helper_dir / 'sol-sm-trust'
  # One rule for repository URLs, read by the helper at run time and built into the app.
  repo_url_re = import('fs').read('helper/repo-url.re').strip()
  policy_path = get_option('prefix') / get_option('datadir') / 'polkit-1' / 'actions' / 'io.github.kubasama.SolSoftwareManager.helper.policy'

  eopkg_conf = configuration_data()
  eopkg_conf.set('HELPER_PATH', helper_path)
  eopkg_conf.set('REFRESH_PATH', refresh_path)
  eopkg_conf.set('TRUST_PATH', trust_path)
  eopkg_conf.set('REPO_URL_RE', repo_url_re.replace('\\', '\\\\'))
  eopkg_conf.set('POLICY_PATH', policy_path)
  eopkg_config_vala = configure_file(input: 'eopkg-config.vala.in', output: 'eopkg-config.vala',
    configuration: eopkg_conf)

  eopkg_vapis = compat_vapis

  libeopkg_backend = static_library('eopkg-backend',
    'pisi-parser.vala',
    'eopkg-index.vala',
    'eopkg-resolver.vala',
    'eopkg-backend.vala',
    'register.vala',
    'origin-provider.vala',
    'helper-client.vala',
    'maintenance-tasks.vala',
    'history.vala',
    eopkg_vapis,
    eopkg_config_vala,
    dependencies: [solsm_dep, posix, json],
  )
  eopkg_dep = declare_dependency(link_with: libeopkg_backend,
    dependencies: [solsm_dep, posix, json],
    include_directories: include_directories('.'))
  backend_deps += eopkg_dep
  backend_registrars += 'SolSM.Eopkg.register'
  backend_mime_types += ['application/x-eopkg']
  backend_keywords += 'eopkg'

  # Root helper. The polkit policy pins this exact path.
  install_data('helper/sol-sm-helper', 'helper/sol-sm-refresh', 'helper/sol-sm-trust',
    install_dir: helper_dir, install_mode: 'rwxr-xr-x')
  install_data('helper/repo-url.re', install_dir: helper_dir, install_mode: 'rw-r--r--')
  policy_conf = configuration_data()
  policy_conf.set('HELPER_PATH', helper_path)
  policy_conf.set('REFRESH_PATH', refresh_path)
  policy_conf.set('TRUST_PATH', trust_path)
  configure_file(input: 'data/io.github.kubasama.SolSoftwareManager.helper.policy.in',
    output: 'io.github.kubasama.SolSoftwareManager.helper.policy',
    configuration: policy_conf,
    install_dir: get_option('datadir') / 'polkit-1' / 'actions')
  # The .eopkg file type (the app's desktop file lists it).
  install_data('data/sol-sm-eopkg.xml', install_dir: get_option('datadir') / 'mime' / 'packages')

  # Its plugin, for packages built from recipes.
  subdir('third-party')
endif
