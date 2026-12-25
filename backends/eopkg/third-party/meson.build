# getsolus/3rd-party recipes, a plugin of the eopkg backend (its OriginProvider).
third_party_enabled = not get_option('third_party').disabled()

if third_party_enabled
  libthirdparty = static_library('third-party', 'recipes.vala', 'register.vala', eopkg_vapis,
    dependencies: [eopkg_dep])
  third_party_dep = declare_dependency(link_with: libthirdparty, dependencies: [eopkg_dep],
    include_directories: include_directories('.'))
  backend_deps += third_party_dep
  backend_registrars += 'SolSM.ThirdParty.register'

  git = find_program('git', required: false)
  if git.found()
    test('recipes', executable('test-recipes', 'tests/test-recipes.vala', test_check,
      dependencies: [third_party_dep]))
  endif
endif
