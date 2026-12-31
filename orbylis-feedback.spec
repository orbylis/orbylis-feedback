
Name:           orbylis-feedback
Version:        27.0
Release:        %autorelease -b 15
Summary:        Report a problem with Orbylis Desktop
License:        GPL-3.0-or-later
URL:            https://github.com/orbylis/orbylis-feedback
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  xorg-x11-server-Xvfb
BuildRequires:  dbus-daemon
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  sassc
BuildRequires:  git
BuildRequires:  pkgconfig(appstream)
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(granite-9)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(libadwaita-1)
BuildRequires:  pkgconfig(gio-unix-2.0)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(libsoup-3.0)
BuildRequires:  pkgconfig(marble-9)
BuildRequires:  pkgconfig(marble-core-1)

%description
Pick an app or component, say what happened, check the report and post it from
your own GitHub account.

It originated at elementary OS (https://github.com/elementary/feedback) and is
now maintained by Orbylis Desktop.

%prep
%autosetup

%build
%meson 
%meson_build

%install
%meson_install
%find_lang org.orbylis.feedback

%check
# as the repositories' CI runs them: a virtual X display, no accessibility bus, software rendering
export LANG=C.UTF-8 NO_AT_BRIDGE=1 GTK_A11Y=none GSK_RENDERER=cairo GSETTINGS_BACKEND=memory GDK_BACKEND=x11
export XDG_RUNTIME_DIR="$(mktemp -d)"
xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- meson test -C %{_vpath_builddir} --print-errorlogs --timeout-multiplier 3

%files -f org.orbylis.feedback.lang
%license LICENSE
%config(noreplace) %{_sysconfdir}/xdg/autostart/org.orbylis.feedback.crashes.desktop
%{_bindir}/org.orbylis.feedback
%{_datadir}/applications/org.orbylis.feedback.desktop
%{_datadir}/glib-2.0/schemas/org.orbylis.feedback.gschema.xml
%{_datadir}/icons/hicolor/32x32/apps/org.orbylis.feedback.svg
%{_datadir}/icons/hicolor/32x32@2/apps/org.orbylis.feedback.svg
%{_datadir}/icons/hicolor/48x48/apps/org.orbylis.feedback.svg
%{_datadir}/icons/hicolor/48x48@2/apps/org.orbylis.feedback.svg
%{_datadir}/icons/hicolor/64x64/apps/org.orbylis.feedback.svg
%{_datadir}/icons/hicolor/64x64@2/apps/org.orbylis.feedback.svg
%{_metainfodir}/org.orbylis.feedback.metainfo.xml

%changelog
%autochangelog
