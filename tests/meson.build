t_core_models = executable(
  'test-core-models',
  ['test_core_models.vala'],
  dependencies: [nogit_core_dep],
  vala_args: nogit_vala_args,
)
test('core_models', t_core_models, suite: 'unit')

t_core_utils = executable(
  'test-core-utils',
  ['support/test_helpers.vala', 'test_core_utils.vala'],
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
  ['support/test_async.vala', 'support/test_helpers.vala', 'test_git_runner.vala'],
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

t_backend_contract = executable(
  'test-backend-contract',
  ['support/test_async.vala', 'support/repo_builder.vala', 'support/backend_harness.vala', 'support/test_helpers.vala', 'test_backend_contract.vala'],
  dependencies: [nogit_git_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('backend_contract', t_backend_contract, suite: 'git', timeout: 120,
  env: {'NOGIT_ASKPASS_BIN': askpass_exe.full_path()},
  depends: [askpass_exe],
)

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
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'support/test_helpers.vala', 'test_registry.vala'],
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

t_operation_outcomes = executable(
  'test-operation-outcomes',
  ['support/test_async.vala', 'support/test_helpers.vala', 'test_operation_outcomes.vala'],
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('operation_outcomes', t_operation_outcomes, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
    'NOGIT_OPS_DIR': meson.project_source_root() / 'src' / 'services' / 'operations' / 'ops',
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
t_test_vm_history = executable(
  'test-vm-history',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'support/vm_test_kit.vala', 'test_vm_history.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('vm_history', t_test_vm_history, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_test_vm_working_tree = executable(
  'test-vm-working-tree',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'support/vm_test_kit.vala', 'test_vm_working_tree.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('vm_working_tree', t_test_vm_working_tree, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_test_vm_refs_and_remotes = executable(
  'test-vm-refs-and-remotes',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'support/vm_test_kit.vala', 'test_vm_refs_and_remotes.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('vm_refs_and_remotes', t_test_vm_refs_and_remotes, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_test_vm_sequencer = executable(
  'test-vm-sequencer',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'support/vm_test_kit.vala', 'test_vm_sequencer.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('vm_sequencer', t_test_vm_sequencer, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_test_vm_submodules = executable(
  'test-vm-submodules',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'support/vm_test_kit.vala', 'test_vm_submodules.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('vm_submodules', t_test_vm_submodules, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_test_vm_tools_and_setup = executable(
  'test-vm-tools-and-setup',
  ['support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala',
   'support/vm_test_kit.vala', 'test_vm_tools_and_setup.vala'],
  dependencies: [nogit_viewmodels_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('vm_tools_and_setup', t_test_vm_tools_and_setup, suite: 'unit',
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_toolbar_layout = executable(
  'test-toolbar-layout',
  ['test_toolbar_layout.vala'],
  dependencies: [nogit_viewmodels_dep],
  vala_args: nogit_vala_args,
)
test('toolbar_layout', t_toolbar_layout, suite: 'unit')

t_vm_toolbar = executable(
  'test-vm-toolbar',
  ['test_vm_toolbar.vala'],
  dependencies: [nogit_viewmodels_dep],
  vala_args: nogit_vala_args,
)
test('vm_toolbar', t_vm_toolbar, suite: 'unit')

t_credentials = executable(
  'test-credentials',
  ['support/test_async.vala', 'support/test_helpers.vala', 'test_credentials.vala'],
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
  t_backend_contract.full_path(),
  t_jobs.full_path(),
  t_session.full_path(),
  t_watcher.full_path(),
  t_registry.full_path(),
  t_cached_backend.full_path(),
  t_services_integration.full_path(),
  t_services_regressions.full_path(),
  t_services_operations.full_path(),
  t_operation_outcomes.full_path(),
  t_services_agents.full_path(),
  t_test_vm_history.full_path(),
  t_test_vm_working_tree.full_path(),
  t_test_vm_refs_and_remotes.full_path(),
  t_test_vm_sequencer.full_path(),
  t_test_vm_submodules.full_path(),
  t_test_vm_tools_and_setup.full_path(),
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
no_fixtures_libs = ':'.join([
  nogit_ui_lib.full_path(),
  nogit_viewmodels_lib.full_path(),
])
test('layering', t_layering, suite: 'unit',
  env: {
    'NOGIT_HEADLESS_BINS': headless_bins,
    'NOGIT_HEADLESS_LIBS': headless_libs,
    'NOGIT_NO_FIXTURES_LIBS': no_fixtures_libs,
  },
  depends: [
    t_core_models, t_core_utils, t_settings,
    t_git_parsers, t_graph_layout, t_patch_builder, t_git_runner, t_cli_backend, t_cli_operations, t_backend_contract,
    t_jobs, t_session, t_watcher, t_registry, t_cached_backend, t_services_integration, t_services_regressions, t_services_operations, t_operation_outcomes, t_services_agents,
    t_test_vm_history, t_test_vm_working_tree, t_test_vm_refs_and_remotes, t_test_vm_sequencer, t_test_vm_submodules, t_test_vm_tools_and_setup, t_credentials, askpass_exe,
    nogit_core_lib, nogit_git_lib, nogit_services_lib,
    nogit_fixtures_lib, nogit_viewmodels_lib, nogit_ui_lib,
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
  ['support/repo_builder.vala', 'support/render_samples.vala', 'test_renderers.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('renderers', t_renderers, suite: 'unit')

t_docking = executable(
  'test-docking',
  ['support/ui_test_kit.vala', 'test_docking.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('docking', t_docking, suite: 'integration', timeout: 120)

t_repository_switching = executable(
  'test-repository-switching',
  ['support/ui_test_kit.vala', 'support/vm_test_kit.vala', 'test_repository_switching.vala'],
  dependencies: [nogit_app_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('repository_switching', t_repository_switching, suite: 'integration', timeout: 180,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'NOGIT_TEST_APP_ID': 'dev.nogit.NoGit.RepositorySwitchStartup',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
  })

t_test_windows_main = executable(
  'test-windows-main',
  ['support/repo_builder.vala', 'support/ui_test_kit.vala', 'support/window_test_kit.vala', 'test_windows_main.vala'],
  dependencies: [nogit_app_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('windows_main', t_test_windows_main, suite: 'integration', timeout: 180,
  env: {'NOGIT_CLI': nogit_exe.full_path(), 'NOGIT_ASKPASS_BIN': askpass_exe.full_path()},
  depends: [nogit_exe, askpass_exe])

t_action_consistency = executable(
  'test-action-consistency',
  ['support/ui_test_kit.vala', 'test_action_consistency.vala'],
  dependencies: [nogit_app_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('action_consistency', t_action_consistency, suite: 'ui', timeout: 60)

t_test_windows_dialogs = executable(
  'test-windows-dialogs',
  ['support/repo_builder.vala', 'support/ui_test_kit.vala', 'support/window_test_kit.vala', 'test_windows_dialogs.vala'],
  dependencies: [nogit_app_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('windows_dialogs', t_test_windows_dialogs, suite: 'integration', timeout: 180,
  env: {'NOGIT_CLI': nogit_exe.full_path(), 'NOGIT_ASKPASS_BIN': askpass_exe.full_path()},
  depends: [nogit_exe, askpass_exe])

t_test_windows_tools = executable(
  'test-windows-tools',
  ['support/repo_builder.vala', 'support/ui_test_kit.vala', 'support/window_test_kit.vala', 'test_windows_tools.vala'],
  dependencies: [nogit_app_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('windows_tools', t_test_windows_tools, suite: 'integration', timeout: 180,
  env: {'NOGIT_CLI': nogit_exe.full_path(), 'NOGIT_ASKPASS_BIN': askpass_exe.full_path()},
  depends: [nogit_exe, askpass_exe])

t_local_workflow = executable(
  'test-local-workflow',
  ['support/ui_test_kit.vala', 'support/perf_kit.vala', 'support/repo_builder.vala', 'support/test_helpers.vala', 'test_local_workflow.vala'],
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

t_submodule_workflow = executable(
  'test-submodule-workflow',
  ['support/ui_test_kit.vala', 'support/test_async.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_submodule_workflow.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test('submodule_workflow', t_submodule_workflow, suite: 'integration', timeout: 240,
  is_parallel: false,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_remote_workflow = executable(
  'test-remote-workflow',
  ['support/ui_test_kit.vala', 'support/perf_kit.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_remote_workflow.vala'],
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
  ['support/ui_test_kit.vala', 'support/perf_kit.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_history_workflow.vala'],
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
  ['support/ui_test_kit.vala', 'support/watch_helpers.vala', 'support/repo_builder.vala', 'test_advanced_workflow.vala'],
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

# These two use posix.vapi (truncate, geteuid, getpid, sysconf), which MinGW lacks.
if not is_windows
t_scale_workflow = executable(
  'test-scale-workflow',
  ['support/repo_builder.vala', 'support/scale_repo.vala', 'support/test_helpers.vala', 'test_scale_workflow.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args + ['--pkg', 'posix'],
)
test('scale_workflow', t_scale_workflow, suite: 'scale', timeout: 600,
  is_parallel: false,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
    'NOGIT_SELF_BIN': t_scale_workflow.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)

t_robustness_repo = executable(
  'test-robustness-repo',
  ['support/repo_builder.vala', 'support/test_helpers.vala', 'test_robustness_repo.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args + ['--pkg', 'posix'],
)
test(
  'robustness_repo',
  t_robustness_repo,
  suite: 'integration',
  is_parallel: false,
  timeout: 120,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SELF_BIN': t_robustness_repo.full_path(),
  },
  depends: [compiled_schemas],
)
endif

t_robustness_content = executable(
  'test-robustness-content',
  ['support/repo_builder.vala', 'test_robustness_content.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test(
  'robustness_content',
  t_robustness_content,
  suite: 'integration',
  is_parallel: false,
  timeout: 120,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
  },
  depends: [compiled_schemas],
)

t_accessibility = executable(
  'test-accessibility',
  ['support/repo_builder.vala', 'support/test_helpers.vala', 'test_accessibility.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test(
  'accessibility',
  t_accessibility,
  suite: 'ui',
  is_parallel: false,
  timeout: 180,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
  },
  depends: [compiled_schemas],
)

t_i18n = executable(
  'test-i18n',
  ['test_i18n.vala'],
  dependencies: [nogit_app_dep],
  vala_args: nogit_vala_args,
)
test(
  'i18n',
  t_i18n,
  suite: 'ui',
  is_parallel: false,
  timeout: 120,
  env: {
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_LOCALE_DIR': nogit_pseudo_locale_dir,
    'NOGIT_SOURCE_ROOT': meson.project_source_root(),
  },
  depends: [compiled_schemas, nogit_pseudo_mo],
)

python3_prog = find_program('python3', required: true)
test(
  'pot_currency',
  python3_prog,
  suite: 'unit',
  args: [
    '-c',
    '''
import pathlib, re, subprocess, tempfile

root = pathlib.Path(r"''' + meson.project_source_root() + '''")
potfiles = [
    l.strip() for l in (root / "po" / "POTFILES.in").read_text(encoding="utf-8").splitlines()
    if l.strip() and not l.strip().startswith("#")
]

# Verify every file in POTFILES.in exists
missing_files = [p for p in potfiles if not (root / p).is_file()]
assert not missing_files, f"Missing files in po/POTFILES.in: {missing_files}"

# Verify every source file with gettext calls or translatable="yes" is listed
pot_set = set(potfiles)
vala_call_re = re.compile(r"(?:^|[^A-Za-z0-9_])(?:_|N_|ngettext|C_)\s*\(")
for p in sorted((root / "src").rglob("*.vala")):
    rel = p.relative_to(root).as_posix()
    if vala_call_re.search(p.read_text(encoding="utf-8")):
        assert rel in pot_set, f"Vala file uses gettext but missing from po/POTFILES.in: {rel}"
for p in sorted((root / "ui").rglob("*.ui")):
    rel = p.relative_to(root).as_posix()
    if "translatable=\"yes\"" in p.read_text(encoding="utf-8"):
        assert rel in pot_set, f"UI file has translatable strings but missing from po/POTFILES.in: {rel}"

# Regenerate .pot and confirm all msgids match po/nogit.pot
with tempfile.TemporaryDirectory() as tmp:
    fresh = pathlib.Path(tmp) / "fresh.pot"
    subprocess.run([
        "xgettext",
        "--from-code=UTF-8",
        "--add-comments=TRANSLATORS",
        "--keyword=_",
        "--keyword=N_",
        "--keyword=C_:1c,2",
        "--keyword=ngettext:1,2",
        "--files-from=" + str(root / "po" / "POTFILES.in"),
        "--directory=" + str(root),
        "--output=" + str(fresh),
    ], check=True)
    def extract_msgids(path):
        ids = set()
        cur = None
        buf = []
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("msgid "):
                if cur == "msgid" and buf:
                    ids.add("".join(buf))
                cur = "msgid"
                buf = [line[6:].strip()[1:-1]]
            elif line.startswith("msgid_plural ") or line.startswith("msgstr"):
                if cur == "msgid" and buf:
                    ids.add("".join(buf))
                cur = None
                buf = []
            elif cur == "msgid" and line.startswith("\""):
                buf.append(line.strip()[1:-1])
        if cur == "msgid" and buf:
            ids.add("".join(buf))
        ids.discard("")
        return ids
    committed_ids = extract_msgids(root / "po" / "nogit.pot")
    fresh_ids = extract_msgids(fresh)
    stale = sorted(committed_ids - fresh_ids)
    missing = sorted(fresh_ids - committed_ids)
    assert not missing, f"po/nogit.pot is stale, missing {len(missing)} msgids (e.g. {missing[:3]}). Run ninja nogit-pot."
    assert not stale, f"po/nogit.pot has {len(stale)} obsolete msgids (e.g. {stale[:3]}). Run ninja nogit-pot."
'''
  ],
)

# Linux install layout (desktop file, metainfo, libexec helper). On Windows,
# build-aux/windows/ci.sh checks the bundle layout instead.
if not is_windows
meson_prog = find_program('meson', required: true)
test(
  'install_layout',
  python3_prog,
  suite: 'unit',
  is_parallel: false,
  timeout: 120,
  args: [
    '-c',
    '''
import json, pathlib, subprocess, tempfile

build_root = pathlib.Path(r"''' + meson.project_build_root() + '''")
src_root = pathlib.Path(r"''' + meson.project_source_root() + '''")
prefix = pathlib.Path(r"''' + get_option('prefix').strip('/') + '''")
libexec = pathlib.Path(r"''' + get_option('libexecdir').strip('/') + '''")

# Check Flatpak manifest parses cleanly and no gtksourceview-5 in meson.build
manifest = json.loads((src_root / "build-aux/flatpak/dev.nogit.NoGit.json").read_text())
assert manifest["id"] == "dev.nogit.NoGit"
assert "gtksourceview-5" not in (src_root / "meson.build").read_text()

# Check --version output
ver_out = subprocess.check_output([str(build_root / "src/app/nogit"), "--version"], text=True).strip()
assert ver_out.startswith("NoGit "), f"Unexpected --version output: {ver_out}"

with tempfile.TemporaryDirectory() as tmp:
    dest = pathlib.Path(tmp)
    subprocess.run([r"''' + meson_prog.full_path() + '''", "install", "-C", str(build_root), "--no-rebuild", "--destdir", str(dest)], check=True)
    root = dest / prefix
    for rel in [
        pathlib.Path("bin/nogit"),
        libexec / "nogit-askpass",
        pathlib.Path("share/applications/dev.nogit.NoGit.desktop"),
        pathlib.Path("share/metainfo/dev.nogit.NoGit.metainfo.xml"),
        pathlib.Path("share/glib-2.0/schemas/dev.nogit.NoGit.gschema.xml"),
        pathlib.Path("share/icons/hicolor/scalable/apps/dev.nogit.NoGit.svg"),
        pathlib.Path("share/icons/hicolor/symbolic/apps/dev.nogit.NoGit-symbolic.svg"),
    ]:
        assert (root / rel).is_file(), f"Missing installed artifact: {root / rel}"
    pseudo = root / "share/locale/en@pseudo"
    assert not pseudo.exists(), f"Test pseudo-locale must not be installed: {pseudo}"
'''
  ],
  depends: [nogit_exe, askpass_exe],
)
endif

# Visual regression against committed PNGs in tests/baseline/.
# Refresh the baselines after an intended UI change with:
#   meson compile -C build update-baseline
# Visual baselines were captured with Linux fonts and rendering; on Windows every screen would
# differ, so the suite runs only off Windows.
if not is_windows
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
endif

t_perf_budgets = executable(
  'test-perf-budgets',
  [
    'support/test_async.vala',
    'support/watch_helpers.vala',
    'support/repo_builder.vala',
    'support/ui_test_kit.vala',
    'support/perf_kit.vala',
    'support/test_helpers.vala', 'test_perf_budgets.vala',
  ],
  dependencies: [nogit_app_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
test('perf_budgets', t_perf_budgets, suite: 'perf', timeout: 240,
  is_parallel: false,
  env: {
    'MALLOC_PERTURB_': '0',
    'GSETTINGS_BACKEND': 'memory',
    'GSETTINGS_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_SCHEMA_DIR': nogit_schema_dir,
    'NOGIT_ASKPASS_BIN': askpass_exe.full_path(),
  },
  depends: [compiled_schemas, askpass_exe],
)
