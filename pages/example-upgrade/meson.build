# Upgrades Example OS to its next release: a template for a page of its own in
# the sidebar. Built only with -Dexamples=true.
if not get_option('examples')
  subdir_done()
endif

libexample_upgrade = static_library('example-upgrade', 'example-upgrade.vala', 'register.vala',
  dependencies: [solsm_gtk_dep])
example_upgrade_dep = declare_dependency(link_with: libexample_upgrade, dependencies: [solsm_gtk_dep],
  include_directories: include_directories('.'))
page_deps += example_upgrade_dep
page_registrars += 'SolSM.ExampleUpgrade.register'
