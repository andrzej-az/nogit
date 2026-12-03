# NoGit.Git: git backend (CLI first), parsers, graph layout, askpass. No GTK.
nogit_git_lib = static_library('nogit_git',
  files('git.vala'),
  dependencies: [nogit_core_dep],
  vala_args: nogit_vala_args,
)
nogit_git_dep = declare_dependency(
  link_with: nogit_git_lib,
  dependencies: [nogit_core_dep],
  include_directories: include_directories('.'),
)
