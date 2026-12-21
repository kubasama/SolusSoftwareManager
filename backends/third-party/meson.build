# getsolus/3rd-party recipes, as an OriginProvider of the eopkg backend.
third_party_enabled = get_variable('eopkg_enabled', false) and not get_option('third_party').disabled()
if get_option('third_party').enabled() and not third_party_enabled
  error('third_party needs the eopkg backend')
endif

if third_party_enabled
  libthirdparty = static_library('third-party', 'recipes.vala', 'register.vala', eopkg_vapis,
    dependencies: [eopkg_dep])
  third_party_dep = declare_dependency(link_with: libthirdparty, dependencies: [eopkg_dep],
    include_directories: include_directories('.'))
  backend_deps += third_party_dep
  extension_registrars += 'SolusSM.ThirdParty.register'

  git = find_program('git', required: false)
  if git.found()
    test('recipes', executable('test-recipes', 'tests/test-recipes.vala', test_check,
      dependencies: [third_party_dep]))
  endif
endif
