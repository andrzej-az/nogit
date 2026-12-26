# RPM spec for NoGit (Fedora; RHEL-likes with GTK >= 4.12 and libgee from EPEL).
# build-aux/rpm/build-rpm.sh makes the source tarball and passes the version:
#   rpmbuild -bb --define "nogit_version 0.9.5" nogit.spec
# Without the define, Version is 0 and rpmbuild stops for want of nogit-0.tar.gz.

Name:           nogit
Version:        %{?nogit_version}%{!?nogit_version:0}
Release:        1%{?dist}
Summary:        Native GTK 4 Git client

License:        GPL-3.0-or-later
URL:            https://github.com/nogit-dev/nogit
Source0:        nogit-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  meson >= 0.62
BuildRequires:  ninja-build
BuildRequires:  vala
BuildRequires:  pkgconfig(gtk4) >= 4.12
BuildRequires:  pkgconfig(glib-2.0) >= 2.76
BuildRequires:  pkgconfig(gee-0.8)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(libsecret-1) >= 0.20
BuildRequires:  gettext
BuildRequires:  git-core >= 2.38
BuildRequires:  python3
BuildRequires:  /usr/bin/glib-compile-schemas
BuildRequires:  desktop-file-utils

Requires:       git-core >= 2.38
Requires:       hicolor-icon-theme

%description
NoGit is a fast native GTK 4 desktop client for Git repositories, with a
virtualized commit graph, a three-way conflict solver, compare, index and
blame tools, and integrated Claude Code and Codex CLI workflows.

%prep
%autosetup -n nogit-%{version}

%build
%meson -Dtests=false
%meson_build

%install
%meson_install

%check
# Built without the test suites (-Dtests=false; ci.sh runs them): check the installed metadata.
desktop-file-validate %{buildroot}%{_datadir}/applications/dev.nogit.NoGit.desktop

# GSettings schemas, the icon cache and the desktop database are refreshed by the file
# triggers of glib2, gtk4 / hicolor-icon-theme and desktop-file-utils.
%files
%{_bindir}/nogit
%{_libexecdir}/nogit-askpass
%{_datadir}/applications/dev.nogit.NoGit.desktop
%{_datadir}/metainfo/dev.nogit.NoGit.metainfo.xml
%{_datadir}/glib-2.0/schemas/dev.nogit.NoGit.gschema.xml
%{_datadir}/icons/hicolor/scalable/apps/dev.nogit.NoGit.svg
%{_datadir}/icons/hicolor/symbolic/apps/dev.nogit.NoGit-symbolic.svg
