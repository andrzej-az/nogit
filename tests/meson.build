t_theme = executable(
  'test-theme-and-icons',
  ['test_theme_and_icons.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('theme_and_icons', t_theme, suite: 'unit')

t_renderers = executable(
  'test-renderers',
  ['test_renderers.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('renderers', t_renderers, suite: 'unit')

t_log_docking = executable(
  'test-log-docking',
  ['test_log_docking.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('log_docking', t_log_docking, suite: 'unit')

t_main_windows_docking = executable(
  'test-main-windows-docking',
  ['test_main_windows_docking.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('main_windows_docking', t_main_windows_docking, suite: 'integration', timeout: 60)

t_window_instantiation = executable(
  'test-window-instantiation',
  ['test_window_instantiation.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('window_instantiation', t_window_instantiation, suite: 'integration', timeout: 90,
  env: {'NOGIT_CLI': nogit_exe.full_path()}, depends: [nogit_exe])

# Visual regression against committed PNGs in tests/baseline/.
# Refresh the baselines after an intended UI change with:
#   meson compile -C build update-baseline
t_visual_baseline = executable(
  'test-visual-baseline',
  ['test_visual_baseline.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
visual_env = {
  'NOGIT_BASELINE_DIR': meson.current_source_dir() / 'baseline',
  'NOGIT_VISUAL_OUT': meson.current_build_dir() / 'visual-out',
}
test('visual_baseline', t_visual_baseline, suite: 'visual', timeout: 180, env: visual_env)

update_env = visual_env
update_env += {'NOGIT_UPDATE_BASELINE': '1'}
run_target('update-baseline', command: [t_visual_baseline], env: update_env)
