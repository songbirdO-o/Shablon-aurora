%define __requires_exclude ^libfreetype\\.so.*|.*libxkbcommon\\.so.*$
%define __provides_exclude_from ^%{_datadir}/%{name}/lib/.*\\.so.*$

Name: ru.pmifi.godotdemo
Summary: Godot demo application for Aurora OS
Version: 0.1.0
Release: 1
License: BSD 3-Clause

%global debug_package %{nil}
%define __os_install_post %{nil}

%description
%{summary}

%prep

%build

%install
PROJECT_DIR="$(pwd)"
if [ ! -d "${PROJECT_DIR}/icons" ]; then
    PROJECT_DIR="$(cd ../.. && pwd)"
fi

install -m 0644 -D "${PROJECT_DIR}/icons/86.png"  %{buildroot}%{_datadir}/icons/hicolor/86x86/apps/%{name}.png
install -m 0644 -D "${PROJECT_DIR}/icons/108.png" %{buildroot}%{_datadir}/icons/hicolor/108x108/apps/%{name}.png
install -m 0644 -D "${PROJECT_DIR}/icons/128.png" %{buildroot}%{_datadir}/icons/hicolor/128x128/apps/%{name}.png
install -m 0644 -D "${PROJECT_DIR}/icons/172.png" %{buildroot}%{_datadir}/icons/hicolor/172x172/apps/%{name}.png

install -m 0644 -D "${PROJECT_DIR}/build/game.pck" %{buildroot}%{_datadir}/%{name}/resources.pck
install -m 0644 -D "${PROJECT_DIR}/rpm/%{name}.desktop" %{buildroot}%{_datadir}/applications/%{name}.desktop

install -m 0755 -D "${PROJECT_DIR}/build/godot-template" %{buildroot}%{_bindir}/%{name}
"${PROJECT_DIR}/build/patchelf" --force-rpath --set-rpath %{_datadir}/%{name}/lib %{buildroot}%{_bindir}/%{name}

SYSROOT=""
for candidate in /opt/cross/%{_target_platform}/sys-root /opt/cross/%{_target_cpu}-*/sys-root; do
    if [ -d "${candidate}" ]; then
        SYSROOT="${candidate}"
        break
    fi
done
echo "Target sysroot: ${SYSROOT:-not found}"

mkdir -p %{buildroot}%{_datadir}/%{name}/lib
for library in libfreetype libxkbcommon; do
    library_found=no
    if [ -n "${SYSROOT}" ]; then
        for library_file in "${SYSROOT}"/usr/lib64/${library}.so.* "${SYSROOT}"/usr/lib/${library}.so.*; do
            if [ -f "${library_file}" ]; then
                install -m 0755 -D "${library_file}" -t %{buildroot}%{_datadir}/%{name}/lib/
                library_found=yes
            fi
        done
    fi
    if [ "${library_found}" = no ]; then
        echo "WARNING: ${library} not found in target sysroot, package may not start on device"
    fi
done

%files
%{_datadir}/icons/hicolor/86x86/apps/%{name}.png
%{_datadir}/icons/hicolor/108x108/apps/%{name}.png
%{_datadir}/icons/hicolor/128x128/apps/%{name}.png
%{_datadir}/icons/hicolor/172x172/apps/%{name}.png
%{_datadir}/%{name}
%{_datadir}/applications/%{name}.desktop
%{_bindir}/%{name}
