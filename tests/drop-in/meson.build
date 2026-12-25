# The smallest backend there is. tools/check-builds.sh copies this folder to
# backends/drop-in and builds: a new package manager must need no change
# anywhere else. Not part of a normal build.
libdropin = static_library('drop-in-backend', 'drop-in.vala',
  dependencies: [solsm_dep], vala_args: ['--vapidir=' + meson.current_source_dir(), '--pkg=dropin-library'])
drop_in_dep = declare_dependency(link_with: libdropin, dependencies: [solsm_dep],
  include_directories: include_directories('.'))
backend_deps += drop_in_dep
backend_registrars += 'SolSM.DropIn.register'
backend_vala_args += '--vapidir=' + meson.current_source_dir()
backend_mime_types += 'application/x-drop-in'
