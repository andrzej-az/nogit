# Cross-compiles NoGit for Windows on Linux. See cross-build.sh for how, and docker-build.sh
# for building and running this image:
#
#   build-aux/windows/cross/docker-build.sh   # build, bundle and installer into build-win-cross/
#
# or by hand, from the source tree:
#
#   docker build -t nogit-win-cross build-aux/windows/cross
#   docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/src" nogit-win-cross
#
# The image holds the toolchain, an MSYS2 UCRT64 sysroot and Inno Setup, all fetched while it is
# built, so builds run offline and repeat until the image is rebuilt (docker build --no-cache to
# update the MSYS2 packages). The tests need Windows: build-aux/windows/ci.sh.
#
# The Arch side is pinned, so the image builds the same until these are moved on purpose: the
# base image by digest, and the packages by an Arch Linux Archive snapshot date
# (https://archive.archlinux.org/repos/<date>/). To update, take a newer dated base tag and its
# digest from Docker Hub and a newer date, or pass --build-arg ARCH_SNAPSHOT= to use the live
# mirrors.
FROM archlinux:base-20261220.0.641360@sha256:ff915a70e9b20e35d4bd0b596df4d5955ad252c3df03b9fcc8f71890ea5ae334
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ARG ARCH_SNAPSHOT=2026/12/23

# Build-machine tools: clang/lld/llvm target Windows; Vala, Meson and the GLib/GTK tools run
# natively. Wine depends on the kernel's ntsync module, which pacman would satisfy by installing
# a kernel; a container runs on the host's, so that dependency is marked as met.
RUN if [[ -n "${ARCH_SNAPSHOT}" ]]; then \
      echo "Server = https://archive.archlinux.org/repos/${ARCH_SNAPSHOT}/\$repo/os/\$arch" \
        > /etc/pacman.d/mirrorlist; \
    fi \
 && pacman -Syyu --noconfirm --needed --assume-installed NTSYNC-MODULE \
      clang lld llvm meson ninja vala pkgconf python zstd tar git \
      glib2 glib2-devel gtk4 libgee json-glib gettext libxml2 \
      wine xorg-server-xvfb \
 && pacman -Scc --noconfirm

# Inno Setup compiles the installer (build-aux/windows/nogit.iss) under Wine. Its setup runs
# once here, silently (Xvfb gives its hidden windows a display), and only the installed program
# is kept: ISCC.exe needs no registry entries, so each build runs it from a Wine prefix of its
# own. Version 6, as nogit.iss and ci.sh expect; the hash is the one GitHub publishes for the
# release asset.
ARG INNO_VERSION=6.7.4
ARG INNO_SHA256=a549929319f9120716677c685535ca4671e4b937b5fdc87e2585f32d8eb30e8c
RUN tag="is-${INNO_VERSION//./_}" \
 && curl -fsSL -o /tmp/innosetup.exe \
      "https://github.com/jrsoftware/issrc/releases/download/${tag}/innosetup-${INNO_VERSION}.exe" \
 && echo "${INNO_SHA256}  /tmp/innosetup.exe" | sha256sum -c - \
 && export WINEPREFIX=/tmp/inno-wine WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml=' \
 && xvfb-run -a wine /tmp/innosetup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- \
      /CURRENTUSER '/DIR=C:\innosetup' \
 && wineserver -w \
 && test -f /tmp/inno-wine/drive_c/innosetup/ISCC.exe \
 && mv /tmp/inno-wine/drive_c/innosetup /opt/innosetup \
 && chmod -R a+rX /opt/innosetup \
 && rm -rf /tmp/inno-wine /tmp/innosetup.exe /tmp/.X* /tmp/xvfb-run.*

COPY msys2-sysroot.py packages.txt /opt/nogit-cross/
RUN sed -e 's/#.*//' -e '/^[[:space:]]*$/d' /opt/nogit-cross/packages.txt \
      | xargs python3 -I /opt/nogit-cross/msys2-sysroot.py /opt/msys2 \
 && chmod -R a+rX /opt/msys2

ENV NOGIT_SYSROOT=/opt/msys2 \
    NOGIT_SYSROOT_FROZEN=1 \
    NOGIT_ISCC=/opt/innosetup/ISCC.exe \
    HOME=/tmp
WORKDIR /src
# The source tree is mounted at /src; the build lands in /src/build-win-cross.
ENTRYPOINT ["build-aux/windows/cross/cross-build.sh"]
CMD ["--installer"]
