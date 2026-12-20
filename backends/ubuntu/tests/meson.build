# Both tests make their own made-up system (gen-fixture.py) and use the helpers in
# pretend mode: nothing is installed. They need a real unprivileged user (the helpers
# ignore the test hooks as root), so they can't run under fakeroot in a package build.
ubuntu_helpers = meson.current_source_dir() / '..' / 'helper'
ubuntu_gen = files('gen-fixture.py')

test('ubuntu-backend', executable('test-ubuntu', 'test-ubuntu.vala', test_check, compat_vapis,
    dependencies: [ubuntu_dep, ubuntu_posix]),
  args: [meson.current_build_dir() / 'fixture-backend', ubuntu_gen, ubuntu_helpers / 'ubuntu-sm-query',
         ubuntu_helpers / 'ubuntu-sm-helper'],
  suite: 'session', timeout: 120)

test('ubuntu-helper', python,
  args: [files('test-helper.py'), meson.current_build_dir() / 'fixture-helper', ubuntu_gen,
         ubuntu_helpers / 'ubuntu-sm-helper', ubuntu_helpers / 'ubuntu-sm-query'],
  suite: 'session', timeout: 120)
