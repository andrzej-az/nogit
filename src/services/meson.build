# NoGit.Services: sessions, watcher, job queue, registry, settings. No GTK.
nogit_services_lib = static_library('nogit_services',
  files('services.vala'),
  dependencies: [nogit_git_dep],
  vala_args: nogit_vala_args,
)
nogit_services_dep = declare_dependency(
  link_with: nogit_services_lib,
  dependencies: [nogit_git_dep],
  include_directories: include_directories('.'),
)
