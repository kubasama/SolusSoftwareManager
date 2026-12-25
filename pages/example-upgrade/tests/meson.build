if not get_option('examples')
  subdir_done()
endif
example_xvfb = find_program('xvfb-run', required: false)
if example_xvfb.found()
  test('example-upgrade', example_xvfb, suite: 'session', args: ['-a', executable('test-example-upgrade',
    'test-example-upgrade.vala', test_check, dependencies: [example_upgrade_dep])], env: ['NO_AT_BRIDGE=1'])
endif
