#!/bin/sh
# Builds a Godot project into signed RPM packages for Aurora OS.
# Runs inside the hub.omp.ru/public/sdk-build-tools container (needs apptool + curl).
#
# Usage: ci/build_rpm.sh [VERSION] [ARCH...]
#   VERSION  package version, e.g. 1.2.0 (default: 0.1.0)
#   ARCH     aarch64 and/or armv7hl (default: both)
set -eu

GODOT_RELEASE_URL="https://github.com/savegame/godot/releases/download/4.4.1-auroraos-4"
GODOT_EDITOR_FILE="Godot.linuxbsd.editor.x86_64"
PCK_PRESET_NAME="Linux"
SPEC_FILE="rpm/ru.pmifi.godotdemo.spec"
CACHE_DIR="${CACHE_DIR:-/tmp/godot-aurora-cache}"

if [ "$#" -gt 0 ]; then
    VERSION="$1"
elif [ -s .version ]; then
    VERSION="$(cat .version)"
else
    VERSION="0.1.0"
fi
if [ "$#" -gt 0 ]; then
    shift
fi
ARCHITECTURES="${*:-aarch64 armv7hl}"

download_if_missing() {
    file_name="$1"
    if [ ! -s "${CACHE_DIR}/${file_name}" ]; then
        echo ">> Downloading ${file_name}"
        curl -fSL --retry 3 -o "${CACHE_DIR}/${file_name}" "${GODOT_RELEASE_URL}/${file_name}"
    fi
}

mkdir -p "${CACHE_DIR}" build out

echo ">> Package version: ${VERSION}, architectures: ${ARCHITECTURES}"
sed -i "s/^Version:.*/Version: ${VERSION}/" "${SPEC_FILE}"

download_if_missing "${GODOT_EDITOR_FILE}"
chmod +x "${CACHE_DIR}/${GODOT_EDITOR_FILE}"

echo ">> Importing resources (ETC2/ASTC textures)"
"${CACHE_DIR}/${GODOT_EDITOR_FILE}" --headless --import || true

echo ">> Exporting PCK"
"${CACHE_DIR}/${GODOT_EDITOR_FILE}" --headless --export-pack "${PCK_PRESET_NAME}" build/game.pck
if [ ! -s build/game.pck ]; then
    echo "ERROR: build/game.pck was not created" >&2
    exit 1
fi

PATCHELF_ARCHIVE="patchelf-0.18.0-x86_64.tar.gz"
if [ ! -s "${CACHE_DIR}/${PATCHELF_ARCHIVE}" ]; then
    echo ">> Downloading patchelf"
    curl -fSL --retry 3 -o "${CACHE_DIR}/${PATCHELF_ARCHIVE}" \
        "https://github.com/NixOS/patchelf/releases/download/0.18.0/${PATCHELF_ARCHIVE}"
fi
tar -xzf "${CACHE_DIR}/${PATCHELF_ARCHIVE}" -C build ./bin/patchelf
mv build/bin/patchelf build/patchelf
chmod +x build/patchelf

SIGN_KEY="certs/regular_key.pem"
SIGN_CERT="certs/regular_cert.pem"
echo ">> Using signing key ${SIGN_KEY} and certificate ${SIGN_CERT}"

for architecture in ${ARCHITECTURES}; do
    case "${architecture}" in
        aarch64) template_file="godot.auroraos.template_release.arm64" ;;
        armv7hl) template_file="godot.auroraos.template_release.arm32" ;;
        *)
            echo "ERROR: unsupported architecture: ${architecture}" >&2
            exit 1
            ;;
    esac

    echo ">> Building RPM for ${architecture}"
    download_if_missing "${template_file}"
    cp "${CACHE_DIR}/${template_file}" build/godot-template

    rm -rf RPMS
    apptool build -s "${SPEC_FILE}" "--${architecture}" --nosign

    if ! ls RPMS/*.rpm >/dev/null 2>&1; then
        echo "ERROR: apptool did not produce RPMS/*.rpm for ${architecture}" >&2
        exit 1
    fi

    echo ">> Signing RPM for ${architecture}"
    echo "" | apptool sign --key "${SIGN_KEY}" --cert "${SIGN_CERT}" RPMS/*.rpm

    cp RPMS/*.rpm out/
done

echo ">> Done. Packages:"
ls -l out/
