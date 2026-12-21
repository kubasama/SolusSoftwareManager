# Device firmware updates through fwupdmgr. Only used if fwupdmgr is installed.
fw_json = dependency('json-glib-1.0', required: get_option('firmware'))
firmware_enabled = fw_json.found() and not get_option('firmware').disabled()

if firmware_enabled
  libfirmware_backend = static_library('firmware-backend',
    'fwupd-backend.vala',
    'register.vala',
    compat_vapis,
    dependencies: [solussm_dep, fw_json],
  )
  firmware_dep = declare_dependency(link_with: libfirmware_backend,
    dependencies: [solussm_dep, fw_json],
    include_directories: include_directories('.'))
  backend_deps += firmware_dep
  backend_registrars += 'SolusSM.Firmware.register'

  # A fake fwupdmgr (Python) with two devices, one needing a restart.
  test('firmware', executable('test-firmware', 'tests/test-firmware.vala', test_check, dependencies: [firmware_dep]),
    args: [meson.current_source_dir() / 'tests' / 'fake-fwupdmgr'])
endif
