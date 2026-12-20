# The Ubuntu backend (apt and dpkg), for Ubuntu and what is built on it.
#
# Reads: ubuntu-sm-query, run as the user, asks apt through python-apt. Changes:
# ubuntu-sm-helper, run as root through pkexec after polkit has asked the user.
#
# Nothing here is known to the app: this backend lists its register function in
# backend_registrars and the app calls it (app/registrars.vala.in). No define, no #if.
ubuntu_json = dependency('json-glib-1.0', required: get_option('ubuntu'))
ubuntu_enabled = ubuntu_json.found() and python.found() and not get_option('ubuntu').disabled()

if ubuntu_enabled
  ubuntu_helper_dir = get_option('prefix') / get_option('libexecdir') / 'ubuntu-sm'
  ubuntu_helper_path = ubuntu_helper_dir / 'ubuntu-sm-helper'
  ubuntu_query_path = ubuntu_helper_dir / 'ubuntu-sm-query'
  ubuntu_policy_path = get_option('prefix') / get_option('datadir') / 'polkit-1' / 'actions' / 'org.solus-sm.ubuntu.policy'

  ubuntu_conf = configuration_data()
  ubuntu_conf.set('HELPER_PATH', ubuntu_helper_path)
  ubuntu_conf.set('QUERY_PATH', ubuntu_query_path)
  ubuntu_conf.set('POLICY_PATH', ubuntu_policy_path)
  ubuntu_config_vala = configure_file(input: 'ubuntu-config.vala.in', output: 'ubuntu-config.vala',
    configuration: ubuntu_conf)

  ubuntu_posix = meson.get_compiler('vala').find_library('posix')

  libubuntu_backend = static_library('ubuntu-backend',
    'query-client.vala',
    'helper-client.vala',
    'ubuntu-backend.vala',
    'register.vala',
    compat_vapis,
    ubuntu_config_vala,
    dependencies: [solussm_dep, ubuntu_json, ubuntu_posix],
  )
  ubuntu_dep = declare_dependency(link_with: libubuntu_backend,
    dependencies: [solussm_dep, ubuntu_json],
    include_directories: include_directories('.'))
  backend_deps += ubuntu_dep
  backend_registrars += 'SolusSM.Ubuntu.register'

  # The helpers. The polkit policy pins the root one's exact path.
  install_data('helper/ubuntu-sm-helper', 'helper/ubuntu-sm-query',
    install_dir: ubuntu_helper_dir, install_mode: 'rwxr-xr-x')
  ubuntu_policy_conf = configuration_data()
  ubuntu_policy_conf.set('HELPER_PATH', ubuntu_helper_path)
  configure_file(input: 'data/org.solus-sm.ubuntu.policy.in',
    output: 'org.solus-sm.ubuntu.policy',
    configuration: ubuntu_policy_conf,
    install_dir: get_option('datadir') / 'polkit-1' / 'actions')

  subdir('tests')
endif
