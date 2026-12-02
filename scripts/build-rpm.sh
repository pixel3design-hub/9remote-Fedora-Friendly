#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:?Usage: build-rpm.sh <upstream-version>}"
MAINTAINER_NAME="${MAINTAINER_NAME:-Cristiano Gariboldo (pixel3design-hub)}"
SOURCE_DIR=/src
OUTPUT_DIR=/out
CONFIG="$SOURCE_DIR/desktop/src-tauri/tauri.conf.json"
CARGO_MANIFEST="$SOURCE_DIR/desktop/src-tauri/Cargo.toml"
DESKTOP_PACKAGE="$SOURCE_DIR/desktop/package.json"

[[ -f "$CONFIG" ]] || { echo "Missing Tauri config: $CONFIG" >&2; exit 1; }
[[ -f "$CARGO_MANIFEST" ]] || { echo "Missing Cargo manifest: $CARGO_MANIFEST" >&2; exit 1; }
[[ -f "$DESKTOP_PACKAGE" ]] || { echo "Missing desktop package manifest: $DESKTOP_PACKAGE" >&2; exit 1; }
[[ "$MAINTAINER_NAME" != *$'\n'* && "$MAINTAINER_NAME" != *$'\r'* ]] || {
  echo "Maintainer name must be a single line" >&2
  exit 1
}
mkdir -p "$OUTPUT_DIR"

# Validate upstream metadata, add Fedora RPM requirements, and skip updater signing:
# this community RPM is unsigned and has no access to the upstream private key.
python3 - "$CONFIG" "$CARGO_MANIFEST" "$DESKTOP_PACKAGE" "$VERSION" "$MAINTAINER_NAME" <<'PY'
import json
import re
import sys
import tomllib
from pathlib import Path

config_path, cargo_path, desktop_path = map(Path, sys.argv[1:4])
expected_version, maintainer = sys.argv[4:6]

config = json.loads(config_path.read_text())
cargo_text = cargo_path.read_text()
cargo = tomllib.loads(cargo_text)
desktop = json.loads(desktop_path.read_text())
versions = {
    "tauri.conf.json": config.get("version"),
    "Cargo.toml": cargo.get("package", {}).get("version"),
    "desktop/package.json": desktop.get("version"),
}
for source, version in versions.items():
    if version != expected_version:
        raise SystemExit(
            f"Upstream release/tag version {expected_version} does not match "
            f"{source} version {version!r}"
        )

icon_paths = config.get("bundle", {}).get("icon", [])
if not icon_paths:
    raise SystemExit("Upstream Tauri config does not list any application icons")
for icon in icon_paths:
    path = config_path.parent / icon
    if not path.is_file():
        raise SystemExit(f"Configured upstream icon is missing: {path}")

bundle = config.setdefault("bundle", {})
bundle["publisher"] = maintainer
bundle["createUpdaterArtifacts"] = False
linux = bundle.setdefault("linux", {})
rpm = linux.setdefault("rpm", {})
rpm["depends"] = ["webkit2gtk4.1", "libayatana-appindicator-gtk3"]
config_path.write_text(json.dumps(config, indent=2) + "\n")

# Keep the Cargo package attribution aligned with the RPM's Packager metadata.
replacement = "authors = " + json.dumps([maintainer])
cargo_text, count = re.subn(r"(?m)^authors\s*=\s*\[[^\]]*\]$", replacement, cargo_text, count=1)
if count != 1:
    raise SystemExit("Could not find package authors in desktop/src-tauri/Cargo.toml")
cargo_path.write_text(cargo_text)
PY

cd "$SOURCE_DIR/desktop"
echo "Building 9Remote ${VERSION} RPM in Fedora $(rpm -E '%{fedora}')"
cargo tauri build --bundles rpm

mapfile -t tauri_rpms < <(find src-tauri/target/release/bundle/rpm -maxdepth 1 -type f -name '*.rpm' -print | sort)
if (( ${#tauri_rpms[@]} != 1 )); then
  printf 'Expected exactly one Tauri RPM, found %d\n' "${#tauri_rpms[@]}" >&2
  find src-tauri/target/release/bundle/rpm -maxdepth 2 -type f -print >&2 || true
  exit 1
fi

tauri_rpm="$(realpath "${tauri_rpms[0]}")"
arch="$(rpm -qp --qf '%{ARCH}' "$tauri_rpm")"
if [[ "$arch" != x86_64 ]]; then
  echo "Expected x86_64 RPM; got $arch" >&2
  exit 1
fi

# Tauri's RPM backend does not populate the RPM Packager header. Rebuild the
# same payload with rpmbuild so the requested maintainer is actually recorded.
rpm_name="$(rpm -qp --qf '%{NAME}' "$tauri_rpm")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
payload="$work/payload"
topdir="$work/rpmbuild"
mkdir -p "$payload" "$topdir/BUILD" "$topdir/BUILDROOT" "$topdir/RPMS" \
  "$topdir/SOURCES/payload" "$topdir/SPECS" "$topdir/SRPMS"
(
  cd "$payload"
  rpm2cpio "$tauri_rpm" | cpio -idm --quiet
)
cp -a "$payload/." "$topdir/SOURCES/payload/"

python3 - "$topdir" "$VERSION" "$MAINTAINER_NAME" "$rpm_name" <<'PY'
import re
import sys
from pathlib import Path

topdir = Path(sys.argv[1])
version, maintainer, rpm_name = sys.argv[2:5]
payload = topdir / "SOURCES" / "payload"
desktop_file = payload / "usr/share/applications/9Remote.desktop"
desktop, count = re.subn(
    r"(?m)^Categories=.*$", "Categories=Development;", desktop_file.read_text()
)
if count != 1:
    raise SystemExit(f"Expected one Categories entry in {desktop_file}")
desktop_file.write_text(desktop)
# Shared system directories belong to Fedora's filesystem package, not this RPM.
paths = sorted(
    (path for path in payload.rglob("*") if path.is_symlink() or not path.is_dir()),
    key=lambda path: str(path),
)
if not paths:
    raise SystemExit("Tauri RPM payload is empty")
if any(any(char.isspace() for char in path.relative_to(payload).as_posix()) for path in paths):
    raise SystemExit("RPM payload contains a path with whitespace; refusing unsafe file list")
(topdir / "SOURCES" / "filelist").write_text(
    "".join(f"/{path.relative_to(payload).as_posix()}\n" for path in paths)
)

spec = f'''Name: {rpm_name}
Version: {version}
Release: 1%{{?dist}}
Summary: Remote terminal access from anywhere
License: Apache-2.0
URL: https://github.com/decolua/9remote
Packager: {maintainer}
BuildArch: x86_64
Requires: webkit2gtk4.1
Requires: libayatana-appindicator-gtk3
AutoReqProv: yes

%description
9Remote desktop application, repackaged for Fedora.

%prep

%build

%install
rm -rf %{{buildroot}}
mkdir -p %{{buildroot}}
cp -a %{{_sourcedir}}/payload/. %{{buildroot}}/

%files -f %{{_sourcedir}}/filelist
%defattr(-,root,root,-)
'''
(topdir / "SPECS" / "9remote.spec").write_text(spec)
PY

rpmbuild -bb --define "_topdir $topdir" "$topdir/SPECS/9remote.spec"
mapfile -t final_rpms < <(find "$topdir/RPMS" -type f -name '*.rpm' -print)
if (( ${#final_rpms[@]} != 1 )); then
  printf 'Expected exactly one final RPM, found %d\n' "${#final_rpms[@]}" >&2
  exit 1
fi

output="$OUTPUT_DIR/9remote-${VERSION}-1.${arch}.rpm"
cp "${final_rpms[0]}" "$output"

requirements="$(rpm -qpR "$output")"
for dependency in webkit2gtk4.1 libayatana-appindicator-gtk3; do
  if ! grep -Fxq "$dependency" <<<"$requirements"; then
    echo "RPM is missing expected dependency: $dependency" >&2
    printf '%s\n' "$requirements" >&2
    exit 1
  fi
done
packager="$(rpm -qp --qf '%{PACKAGER}' "$output")"
if [[ "$packager" != "$MAINTAINER_NAME" ]]; then
  echo "RPM Packager metadata mismatch: expected '$MAINTAINER_NAME', got '$packager'" >&2
  exit 1
fi
final_name="$(rpm -qp --qf '%{NAME}' "$output")"
if [[ "$final_name" != "$rpm_name" ]]; then
  echo "RPM package name changed while repacking: $rpm_name -> $final_name" >&2
  exit 1
fi
rpm -qp --qf 'Package: %{NAME}\nVersion: %{VERSION}-%{RELEASE}\nArchitecture: %{ARCH}\nPackager: %{PACKAGER}\n' "$output"
echo "Created $output"
