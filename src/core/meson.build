# NoGit.Core: domain models, errors, async utilities. GLib/GIO/Gee only, no GTK.
git_rev = run_command('git', 'rev-parse', '--short', 'HEAD', check: false)
vcs_tag_val = (git_rev.returncode() == 0) ? ('git ' + git_rev.stdout().strip()) : 'unknown'

build_cfg_data = configuration_data()
build_cfg_data.set('LIBEXECDIR', get_option('prefix') / get_option('libexecdir'))
build_cfg_data.set('LOCALEDIR', get_option('prefix') / get_option('localedir'))
build_cfg_data.set('VERSION', meson.project_version())
build_cfg_data.set('VCS_TAG', vcs_tag_val)
build_cfg_data.set('SCHEMA_DIR', get_option('prefix') / get_option('datadir') / 'glib-2.0' / 'schemas')
build_cfg_data.set('BUILD_SCHEMA_DIR', meson.project_build_root() / 'data')
# Windows-only C helpers and the system libraries they need (advapi32 is linked by default).
core_win32_sources = is_windows ? files('util/win32_path.c', 'util/win32_security.c', 'util/win32_spawn.c') : []
# gio-windows-2.0: GWin32InputStream/GWin32OutputStream, for the pipes win32_spawn.c creates.
core_win32_deps = is_windows ? [cc.find_library('bcrypt'), dependency('gio-windows-2.0')] : []

build_config_vala = configure_file(
  input: 'build_config.vala.in',
  output: 'build_config.vala',
  configuration: build_cfg_data,
)

nogit_core_lib = static_library('nogit_core',
  files(
    'app_info.vala',
    'errors.vala',
    'oid.vala',
    'git_version.vala',
    'util/async_util.vala',
    'util/path_util.vala',
    'util/install_paths.vala',
    'util/platform_security.vala',
    'util/child_process.vala',
    'util/lru_cache.vala',
    'util/json_store.vala',
    'util/debouncer.vala',
    'util/similarity.vala',
    'util/startup_profiler.vala',
    'models/repo_info.vala',
    'models/operation_state.vala',
    'models/signature.vala',
    'models/commit.vala',
    'models/ref.vala',
    'models/status.vala',
    'models/diff.vala',
    'models/blame.vala',
    'models/stash.vala',
    'models/reflog.vala',
    'models/config.vala',
    'models/conflict.vala',
    'models/worktree.vala',
    'models/submodule.vala',
    'models/investigate.vala',
    'models/agent.vala',
  ) + [build_config_vala] + core_win32_sources,
  dependencies: nogit_base_deps + core_win32_deps,
  vala_args: nogit_vala_args,
)
nogit_core_dep = declare_dependency(
  link_with: nogit_core_lib,
  dependencies: nogit_base_deps + core_win32_deps,
  include_directories: include_directories('.'),
)
