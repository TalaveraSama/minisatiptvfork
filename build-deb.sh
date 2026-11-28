#!/bin/bash
set -euo pipefail

# Build and package minisatip into a .deb
# Usage: build-deb.sh <source-dir> [output-dir]
# Env:
#   CC, CXX          compiler (default: cc/c++)
#   EXTRA_CMAKE_FLAGS  extra flags for the cmake configure step

SRC="${1:-/mnt/c/Users/Dororo/Documents/deepseek-harness/FORK SAT IPTV/minisatip}"
OUT="${2:-/mnt/c/Users/Dororo/Documents/deepseek-harness/FORK SAT IPTV/debs}"

VERSION="2.0.209"
DEB_REVISION="1"
ARCH="amd64"
PKG="minisatip"
MAINTAINER="TalaveraSama <108017945+TalaveraSama@users.noreply.github.com>"

WORKROOT="$(mktemp -d)"
BUILD="$WORKROOT/build"
WORK="$WORKROOT/pkgwork"
STAGE="${WORK}/${PKG}_${VERSION}-${DEB_REVISION}_${ARCH}"
trap 'rm -rf "$WORKROOT"' EXIT

echo "=== [1/5] Building (CC=${CC:-default} CXX=${CXX:-default}) ==="
CMAKE_ARGS=(
  -DCMAKE_BUILD_TYPE=Release
  -DVERSION_STRING="$VERSION"
  -DDVBCSA=OFF
  -DNETCVCLIENT=OFF
  -DSRT=OFF
  -DBUILD_TESTING=OFF
)
# Optional: statically link libstdc++/libgcc to avoid a runtime libstdc++6
# version requirement (used for Ubuntu 22.04, which ships libstdc++6 12.x
# while the build uses g++-13).
if [ -n "${LINKER_FLAGS:-}" ]; then
  CMAKE_ARGS+=("-DCMAKE_EXE_LINKER_FLAGS=$LINKER_FLAGS")
fi
cmake -S "$SRC" -B "$BUILD" "${CMAKE_ARGS[@]}" >/dev/null
cmake --build "$BUILD" -j "$(nproc)" >/dev/null

echo "=== [2/5] Staging files ==="
mkdir -p "$STAGE/DEBIAN" \
         "$STAGE/usr/bin" \
         "$STAGE/usr/share/minisatip" \
         "$STAGE/etc" \
         "$STAGE/usr/lib/systemd/system"

install -m 755 "$BUILD/minisatip" "$STAGE/usr/bin/minisatip"
cp -r "$SRC/html" "$STAGE/usr/share/minisatip/html"
find "$STAGE/usr/share/minisatip/html" -type f -exec chmod 644 {} \;
find "$STAGE/usr/share/minisatip/html" -type d -exec chmod 755 {} \;
cp "$SRC/debian/minisatip.conf" "$STAGE/etc/minisatip.conf"
cp "$SRC/debian/service"      "$STAGE/usr/lib/systemd/system/minisatip.service"
sed -i 's|ExecStart=/usr/bin/minisatip -f |ExecStart=/usr/bin/minisatip -f -R /usr/share/minisatip/html |' "$STAGE/usr/lib/systemd/system/minisatip.service"
cp "$SRC/debian/minisatip.path" "$STAGE/usr/lib/systemd/system/minisatip.path"
chmod 644 "$STAGE/etc/minisatip.conf" \
          "$STAGE/usr/lib/systemd/system/minisatip.service" \
          "$STAGE/usr/lib/systemd/system/minisatip.path"

echo "=== [3/5] Computing dependencies ==="
DEPENDS=$(cd "$SRC" && dpkg-shlibdeps -O "$STAGE/usr/bin/minisatip" 2>/dev/null | sed -n 's/^shlibs:Depends=//p')
[ -n "$DEPENDS" ] || DEPENDS="libc6"
echo "  -> $DEPENDS"

INSTALLED_SIZE=$(du -sk "$STAGE" | cut -f1)

echo "=== [4/5] Writing control files ==="
cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG
Version: ${VERSION}-${DEB_REVISION}
Section: video
Priority: optional
Architecture: $ARCH
Maintainer: $MAINTAINER
Installed-Size: $INSTALLED_SIZE
Depends: $DEPENDS, adduser
Description: SAT>IP server using local DVB-S2, DVB-C, DVB-T or ATSC cards
 Minisatip is a multi-threaded satip server that runs under Linux.
 It is tested with DVB-S, DVB-S2, DVB-T, DVB-T2, DVB-C, DVB-C2, ATSC
 and ISDB-T cards. The application streams requested data to multiple
 clients simultaneously.
 .
 This build enables Linux DVB, DVB-CA hardware descrambling (libssl)
 and DDCI. DVB-CSA (libdvbcsa), NetCeiver and SRT are disabled.
EOF

cat > "$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
    if ! getent passwd minisatip >/dev/null 2>&1; then
        adduser --quiet --system --group --no-create-home \
            --home /var/lib/minisatip --shell /usr/sbin/nologin minisatip
    fi
    mkdir -p /var/lib/minisatip /var/cache/minisatip
    chown -R minisatip:minisatip /var/lib/minisatip /var/cache/minisatip
    chmod 755 /var/lib/minisatip /var/cache/minisatip
    # Access to /dev/dvb/* (root:video) for tuning DVB cards
    if ! id -nG minisatip 2>/dev/null | grep -qw video; then
        usermod -aG video minisatip
    fi
fi
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postinst"

cat > "$STAGE/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "purge" ]; then
    rm -rf /var/lib/minisatip
fi
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postrm"

printf '/etc/minisatip.conf\n' > "$STAGE/DEBIAN/conffiles"

echo "=== [5/5] Building .deb ==="
mkdir -p "$OUT"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT/${PKG}_${VERSION}-${DEB_REVISION}_${ARCH}.deb"

echo "=== Done ==="
ls -la "$OUT"
