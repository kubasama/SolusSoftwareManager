# The Flatpak backend, using libflatpak. Privileged changes go through Flatpak's own system helper.
flatpak_lib = dependency('flatpak', version: '>= 1.10', required: get_option('flatpak'))
flatpak_enabled = flatpak_lib.found()

if flatpak_enabled
  libflatpak_backend = static_library('flatpak-backend',
    'flatpak-backend.vala',
    'stage-progress.vala',
    'register.vala',
    compat_vapis,
    dependencies: [solsm_dep, flatpak_lib],
    # libflatpak has no vapi, so ours is used.
    vala_args: ['--vapidir=' + meson.current_source_dir()],
  )
  flatpak_dep = declare_dependency(link_with: libflatpak_backend,
    dependencies: [solsm_dep, flatpak_lib],
    include_directories: include_directories('.'))
  backend_deps += flatpak_dep
  backend_registrars += 'SolSM.Fp.register'
  backend_vala_args += '--vapidir=' + meson.current_source_dir()
  backend_mime_types += ['application/vnd.flatpak', 'application/vnd.flatpak.ref']
  backend_keywords += 'flatpak'
endif

if flatpak_enabled and find_program('ostree', required: false).found()
  fp_fixture = meson.current_build_dir() / 'tests' / 'home'
  test('flatpak', executable('test-flatpak', 'tests/test-flatpak.vala',
      dependencies: [flatpak_dep, meson.get_compiler('vala').find_library('posix')],
      vala_args: ['--vapidir=' + meson.current_source_dir()]),
    is_parallel: false,
    timeout: 90,
    env: ['HOME=' + fp_fixture, 'XDG_DATA_HOME=' + fp_fixture / '.local/share',
          'FLATPAK_USER_DIR=' + fp_fixture / '.local/share/flatpak',
          'FLATPAK_SYSTEM_DIR=' + fp_fixture / 'system'],
    depends: custom_target('flatpak-fixture', output: 'flatpak-fixture.stamp', capture: true,
      build_always_stale: true,
      command: [files('tests/setup-fixture.sh'), fp_fixture]))
endif
