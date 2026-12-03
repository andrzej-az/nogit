# NoGit.Core: domain models, errors, async utilities. GLib/GIO/Gee only, no GTK.
nogit_core_lib = static_library('nogit_core',
  files('app_info.vala'),
  dependencies: nogit_base_deps,
  vala_args: nogit_vala_args,
)
nogit_core_dep = declare_dependency(
  link_with: nogit_core_lib,
  dependencies: nogit_base_deps,
  include_directories: include_directories('.'),
)
