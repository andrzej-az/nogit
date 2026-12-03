# NoGit.ViewModels: one view model per screen/panel. No GTK.
# Stage 1: depends on fixtures for its data types until core models exist (Stage 2).
nogit_viewmodels_lib = static_library('nogit_viewmodels',
  files(
    'view_model.vala',
    'dialogs/commit_dialog_vm.vala',
  ),
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  vala_args: nogit_vala_args,
)
nogit_viewmodels_dep = declare_dependency(
  link_with: nogit_viewmodels_lib,
  dependencies: [nogit_services_dep, nogit_fixtures_dep],
  include_directories: include_directories('.'),
)
