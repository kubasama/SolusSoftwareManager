# Only with the eopkg backend (this folder is picked up by the top-level meson.build).
if not eopkg_enabled
  subdir_done()
endif

fixture_dir = meson.current_build_dir() / 'fixture'
fixture = custom_target('eopkg-fixture', output: 'fixture.stamp', build_always_stale: true,
  command: [python, files('gen-fixture.py'), fixture_dir],
  capture: true)

# Also a probe: with no argument it reads the real /var/lib/eopkg.
#   ./build/backends/eopkg/tests/test-eopkg [--timing via SOL_SM_TIMING=1]
# These cover the third-party module too, so they need it.
if third_party_enabled
  eopkg_probe = executable('test-eopkg', 'test-eopkg.vala', dependencies: [third_party_dep])
  test('eopkg', eopkg_probe, args: [fixture_dir], depends: fixture)

  test('eopkg-index', executable('test-index', 'test-index.vala', test_check, dependencies: [third_party_dep]),
    args: [fixture_dir], depends: fixture, timeout: 60)

  plan_test = executable('test-plan', 'test-plan.vala', dependencies: [third_party_dep])
  test('plan', plan_test, depends: fixture, is_parallel: false,
    args: [fixture_dir,
           meson.current_source_dir() / '..' / 'helper' / 'sol-sm-helper',
           meson.current_source_dir() / 'fake-pisi'])
endif

# Suite 'session': needs the real user id (it checks how the helper behaves as
# root and as a user), so it can't run under fakeroot in a package build.
test('helper', python, args: [files('test-helper.py')], suite: 'session')

# JSON events -> ProgressSink calls, no helper process needed.
test('helper-events', executable('test-helper-events', 'test-helper-events.vala', test_check,
  dependencies: [eopkg_dep]))

# History + rollback + repository management (helper with the fake eopkg).
test('eopkg-history', executable('test-history', 'test-history.vala', test_check, dependencies: [eopkg_dep]),
  depends: fixture, is_parallel: false,
  args: [fixture_dir, meson.current_source_dir() / '..' / 'helper' / 'sol-sm-helper',
         meson.current_source_dir() / 'fake-pisi'])

# The helper on eopkg's real code, in a temporary folder. Skipped where there is no eopkg 6.
test('real-eopkg', python, args: [files('test-real-eopkg.py')], suite: 'session', timeout: 180)
