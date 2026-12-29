#!/usr/bin/env bash
# Download pinned bridge and driver packages into the isolated CI directory.
# The packaging container only dpkg -i these files. No apt-get inside the image.
set -euo pipefail

ros_distro="${ROS_DISTRO:?set ROS_DISTRO}"
arch="${XGC2_DEB_ARCH:-$(dpkg --print-architecture)}"
out_dir="${1:?output directory}"
case "${ros_distro}" in
  melodic) distribution="bionic" ;;
  noetic) distribution="focal" ;;
  *)
    echo "unsupported ROS_DISTRO=${ros_distro}" >&2
    exit 1
    ;;
esac

case "$arch" in
  amd64|arm64) ;;
  *) echo "unsupported Debian architecture $arch" >&2; exit 2 ;;
esac
mkdir -p -- "$out_dir"
shopt -s nullglob dotglob
contents=("$out_dir"/*)
shopt -u nullglob dotglob
if [[ -L "$out_dir" || ! -r "$out_dir" || ! -x "$out_dir" || ${#contents[@]} != 0 ]]; then
  echo "expected an empty private download directory: $out_dir" >&2
  exit 1
fi

# Resolve exact package identities from a signed, isolated APT view. Pool
# prefixes and Architecture: all filenames belong to the repository index.
apt_state="$(mktemp -d)"
trap 'rm -rf "${apt_state}"' EXIT
mkdir -p "${apt_state}/lists/partial" "${apt_state}/cache/archives/partial" "${apt_state}/empty"
touch "${apt_state}/status" "${apt_state}/empty.conf"
XGC2_APT_LIST_FILE="${apt_state}/sources.list" \
XGC2_APT_KEYRING="${apt_state}/keyring.gpg" \
  bash "$(dirname "$0")/product-apt.sh" "$distribution" main "$arch"
cat > "${apt_state}/apt.conf" <<EOF
Dir::Etc::sourcelist "${apt_state}/sources.list";
Dir::Etc::sourceparts "${apt_state}/empty";
Dir::Etc::parts "${apt_state}/empty";
Dir::Etc::main "${apt_state}/empty.conf";
Dir::Etc::netrc "${apt_state}/empty.conf";
Dir::Etc::netrcparts "${apt_state}/empty";
Dir::State "${apt_state}";
Dir::State::lists "${apt_state}/lists";
Dir::State::status "${apt_state}/status";
Dir::Cache "${apt_state}/cache";
APT::Architecture "${arch}";
APT::Architectures { "${arch}"; };
APT::Sandbox::User "$(id -un)";
Acquire::Languages "none";
EOF
apt_get=(apt-get)
APT_CONFIG="${apt_state}/apt.conf" "${apt_get[@]}" -o APT::Update::Error-Mode=any update

sdk="$(cd "$(dirname "$0")" && pwd)/sdk-version.sh"
fetch() {
  local version
  version="$(APT_CONFIG="$apt_state/apt.conf" XGC2_APT_LIST_FILE="$apt_state/sources.list" \
    bash "$sdk" "$1" "$distribution")"
  # APT uses the authenticated Filename/SHA256, including Architecture: all,
  # and verifies package bytes rather than trusting an existing cache file.
  (cd "${out_dir}" && APT_CONFIG="${apt_state}/apt.conf" "${apt_get[@]}" download "${1}:${arch}=${version}")
}

# Native HOLD link dependencies, including their SDK inputs, are installed
# from the same distribution as the driver. No cross-distribution fallback.
fetch libxgc-chassis-hold2
fetch libxgc-chassis-hold-dev
# Offline closure of the HOLD binaries and SDK. The Scout node has no
# direct XRPC include or link. Do not add an XRPC release prerequisite.
fetch libxgc-xrpc-udp2
if [[ "$distribution" == focal ]]; then
  fetch libxgc-xrpc-udp-dev
  fetch libxgc-xrpc3
  fetch libxgc-xrpc-dev
fi
fetch "ros-$ros_distro-scout-msgs"
fetch "ros-$ros_distro-xgc-scout-description"
fetch "ros-$ros_distro-swarm-ros-bridge"
ls -l "$out_dir"
