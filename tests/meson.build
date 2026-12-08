t_core_models = executable(
  'test-core-models',
  ['test_core_models.vala'],
  dependencies: [nogit_core_dep],
  vala_args: nogit_vala_args,
)
test('core_models', t_core_models, suite: 'unit')

t_core_utils = executable(
  'test-core-utils',
  ['test_core_utils.vala'],
  dependencies: [nogit_core_dep],
  vala_args: nogit_vala_args,
)
test('core_utils', t_core_utils, suite: 'unit')

t_settings = executable(
  'test-settings',
  ['test_settings.vala'],
  dependencies: [nogit_services_dep],
  vala_args: nogit_vala_args,
)
test('settings', t_settings, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SELF_BIN': t_settings.full_path(),
  },
  depends: [compiled_schemas],
)

t_git_parsers = executable(
  'test-git-parsers',
  ['test_git_parsers.vala'],
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
test('git_parsers', t_git_parsers, suite: 'unit')

t_graph_layout = executable(
  'test-graph-layout',
  ['test_graph_layout.vala'],
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
test('graph_layout', t_graph_layout, suite: 'unit')

t_patch_builder = executable(
  'test-patch-builder',
  ['test_patch_builder.vala'],
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
test('patch_builder', t_patch_builder, suite: 'unit')

t_git_runner = executable(
  'test-git-runner',
  ['support/test_async.vala', 'test_git_runner.vala'],
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
test('git_runner', t_git_runner, suite: 'git')

t_cli_backend = executable(
  'test-cli-backend',
  ['support/test_async.vala', 'support/repo_builder.vala', 'test_cli_backend.vala'],
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
test('cli_backend', t_cli_backend, suite: 'git', timeout: 60)

t_cli_operations = executable(
  'test-cli-operations',
  ['support/test_async.vala', 'support/repo_builder.vala', 'test_cli_operations.vala'],
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
test('cli_operations', t_cli_operations, suite: 'git', timeout: 60,
  env: {'NOGIT_ASKPASS_BIN': askpass_exe.full_path()},
  depends: [askpass_exe],
)

t_fake_backend = executable(
  'test-fake-backend',
  ['support/test_async.vala', 'test_fake_backend.vala'],
  dependencies: [nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('fake_backend', t_fake_backend, suite: 'unit')

t_fake_operations = executable(
  'test-fake-operations',
  ['support/test_async.vala', 'test_fake_operations.vala'],
  dependencies: [nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('fake_operations', t_fake_operations, suite: 'unit')

t_jobs = executable(
  'test-jobs',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'test_jobs.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('jobs', t_jobs, suite: 'unit')

t_session = executable(
  'test-session',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'test_session.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('session', t_session, suite: 'unit')

t_watcher = executable(
  'test-watcher',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_watcher.vala'],
  dependencies: [nogit_services_dep],
  vala_args: nogit_vala_args,
)
test('watcher', t_watcher, suite: 'git', timeout: 60)

t_registry = executable(
  'test-registry',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_registry.vala'],
  dependencies: [nogit_services_dep],
  vala_args: nogit_vala_args,
)
test('registry', t_registry, suite: 'unit')

t_cached_backend = executable(
  'test-cached-backend',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'test_cached_backend.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('cached_backend', t_cached_backend, suite: 'unit')

t_services_regressions = executable(
  'test-services-regressions',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_services_regressions.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('services_regressions', t_services_regressions, suite: 'git', timeout: 90,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
  },
  depends: [compiled_schemas],
)

t_services_integration = executable(
  'test-services-integration',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_services_integration.vala'],
  dependencies: [nogit_viewmodels_dep],
  vala_args: nogit_vala_args,
)
test('services_integration', t_services_integration, suite: 'git', timeout: 60,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
  },
  depends: [compiled_schemas],
)

t_services_operations = executable(
  'test-services-operations',
  ['support/test_async.vala', 'test_services_operations.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('services_operations', t_services_operations, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_services_agents = executable(
  'test-services-agents',
  ['support/test_async.vala', 'support/repo_builder.vala', 'test_services_agents.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('services_agents', t_services_agents, suite: 'git', timeout: 60,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SRC_ROOT': meson.project_source_root(),
  },
  depends: [compiled_schemas],
)

t_layering = executable(
  'test-layering',
  ['test_layering.vala'],
  dependencies: [nogit_core_dep],
  vala_args: nogit_vala_args,
)
t_viewmodels = executable(
  'test-viewmodels',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'test_viewmodels.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('viewmodels', t_viewmodels, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_credentials = executable(
  'test-credentials',
  ['support/test_async.vala', 'test_credentials.vala'],
  dependencies: [nogit_viewmodels_dep],
  vala_args: nogit_vala_args,
)
test('credentials', t_credentials, suite: 'git', timeout: 60,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
    'NOGIT_SELF_BIN': t_credentials.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

headless_bins = ':'.join([
  t_core_models.full_path(),
  t_core_utils.full_path(),
  t_settings.full_path(),
  t_git_parsers.full_path(),
  t_graph_layout.full_path(),
  t_patch_builder.full_path(),
  t_git_runner.full_path(),
  t_cli_backend.full_path(),
  t_cli_operations.full_path(),
  t_fake_backend.full_path(),
  t_fake_operations.full_path(),
  t_jobs.full_path(),
  t_session.full_path(),
  t_watcher.full_path(),
  t_registry.full_path(),
  t_cached_backend.full_path(),
  t_services_integration.full_path(),
  t_services_regressions.full_path(),
  t_services_operations.full_path(),
  t_services_agents.full_path(),
  t_viewmodels.full_path(),
  t_credentials.full_path(),
  askpass_exe.full_path(),
])
headless_libs = ':'.join([
  nogit_core_lib.full_path(),
  nogit_git_lib.full_path(),
  nogit_services_lib.full_path(),
  nogit_fixtures_lib.full_path(),
  nogit_viewmodels_lib.full_path(),
])
test('layering', t_layering, suite: 'unit',
  env: {
    'NOGIT_HEADLESS_BINS': headless_bins,
    'NOGIT_HEADLESS_LIBS': headless_libs,
  },
  depends: [
    t_core_models, t_core_utils, t_settings,
    t_git_parsers, t_graph_layout, t_patch_builder, t_git_runner, t_cli_backend, t_cli_operations, t_fake_backend, t_fake_operations,
    t_jobs, t_session, t_watcher, t_registry, t_cached_backend, t_services_integration, t_services_regressions, t_services_operations, t_services_agents,
    t_viewmodels, t_credentials, askpass_exe,
    nogit_core_lib, nogit_git_lib, nogit_services_lib,
    nogit_fixtures_lib, nogit_viewmodels_lib,
  ],
)

t_theme = executable(
  'test-theme-and-icons',
  ['test_theme_and_icons.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('theme_and_icons', t_theme, suite: 'unit')

t_renderers = executable(
  'test-renderers',
  ['support/repo_builder.vala', 'test_renderers.vala'],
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
  ['support/repo_builder.vala', 'test_window_instantiation.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('window_instantiation', t_window_instantiation, suite: 'integration', timeout: 180,
  env: {'NOGIT_CLI': nogit_exe.full_path(), 'NOGIT_ASKPASS_BIN': askpass_exe.full_path()},
  depends: [nogit_exe, askpass_exe])

t_local_workflow = executable(
  'test-local-workflow',
  ['support/repo_builder.vala', 'test_local_workflow.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('local_workflow', t_local_workflow, suite: 'integration', timeout: 180,
  is_parallel: false,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
  },
  depends: [compiled_schemas],
)

t_remote_workflow = executable(
  'test-remote-workflow',
  ['support/watch_helpers.vala', 'support/repo_builder.vala', 'test_remote_workflow.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('remote_workflow', t_remote_workflow, suite: 'integration', timeout: 240,
  is_parallel: false,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_history_workflow = executable(
  'test-history-workflow',
  ['support/watch_helpers.vala', 'support/repo_builder.vala', 'test_history_workflow.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('history_workflow', t_history_workflow, suite: 'integration', timeout: 240,
  is_parallel: false,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_advanced_workflow = executable(
  'test-advanced-workflow',
  ['support/watch_helpers.vala', 'support/repo_builder.vala', 'test_advanced_workflow.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('advanced_workflow', t_advanced_workflow, suite: 'integration', timeout: 240,
  is_parallel: false,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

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
