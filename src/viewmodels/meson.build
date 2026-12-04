# NoGit.ViewModels: one view model per screen/panel. No GTK.
nogit_viewmodels_lib = static_library('nogit_viewmodels',
  files(
    'view_model.vala',
    'repository_view_model.vala',
    'format.vala',
    'setup/welcome_wizard_vm.vala',
    'setup/repo_selection_vm.vala',
    'panels/branches_panel_vm.vala',
    'panels/repositories_panel_vm.vala',
    'panels/graph_panel_vm.vala',
    'dialogs/commit_dialog_vm.vala',
  ),
  dependencies: [nogit_services_dep],
  vala_args: nogit_vala_args,
)
nogit_viewmodels_dep = declare_dependency(
  link_with: nogit_viewmodels_lib,
  dependencies: [nogit_services_dep],
  include_directories: include_directories('.'),
)
