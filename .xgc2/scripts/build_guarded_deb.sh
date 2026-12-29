#!/usr/bin/env bash
# Attach the same legacy-state check to every package, including optional ones.
set -euo pipefail

write_copyright() {
  local package_root="$1" repo_root package component doc input scope=""
  repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
  package="$(sed -n 's/^Package: //p' "$package_root/DEBIAN/control")"
  if [[ ! "$package" =~ ^ros-[a-z0-9]+-xgc-agilex(-[a-z0-9-]+)?$ ]]; then
    echo "No copyright mapping for package: $package" >&2
    return 1
  fi
  component="${package#*-xgc-agilex}"
  local chassis="$repo_root/onboard/ros1/chassis/src"
  local lidar="$repo_root/onboard/ros1/sensors/src/lidar/rslidar_sdk"
  local reviewed="$repo_root/.xgc2/licenses"
  local stopwatch=$'UGV SDK separately licensed src/stopwatch.hpp:\nCopyright (c) 2019 sailormoon <http://unlicense.org>\nCopyright (c) 2020 Ruixiang Du (rdu)\nLicense: <http://unlicense.org>'
  local -a inputs=()
  # UGV and Scout use the WRP/Asio headers through the SDK's include chain.
  local -a wrp=("$chassis/wrp_io/LICENSE" "$chassis/wrp_io/include/asio/COPYING"
                "$chassis/wrp_io/include/asio/LICENSE_1_0.txt")
  local -a sdk=("$chassis/ugv_sdk/LICENSE" "${wrp[@]}")
  case "$component" in
    -wrp-io)
      inputs=("${wrp[@]}")
      ;;
    -ugv-sdk)
      inputs=("${sdk[@]}")
      scope="$stopwatch"
      inputs+=("$repo_root/LICENSES/Unlicense.txt")
      ;;
    -rslidar-sdk)
      inputs=("$lidar/LICENSE" "$lidar/src/rs_driver/LICENSE")
      ;;
    -scout-base)
      inputs=("$reviewed/scout-base.copyright" "${sdk[@]}")
      scope="$stopwatch"
      inputs+=("$repo_root/LICENSES/Unlicense.txt")
      ;;
    -serial-imu)
      inputs=("$reviewed/serial-imu.copyright" "$repo_root/onboard/ros1/sensors/src/imu/serial_imu/LICENSE")
      ;;
    -onboard-autostart|-onboard-teleop|-onboard-rviz|-swarm-ros-bridge)
      scope='Copyright (c) 2026 XGC Team contributors.'
      inputs=("$repo_root/LICENSE")
      ;;
    ''|-chassis)
      scope='This metapackage carries dependency metadata and documentation. Dependencies are licensed separately; this notice grants no additional rights.'
      ;;
    *)
      echo "No copyright mapping for package: $package" >&2
      return 1
      ;;
  esac

  for input in "${inputs[@]}"; do
    if [[ ! -f "$input" || -L "$input" || ! -s "$input" ]]; then
      echo "$package: missing copyright input ${input#"$repo_root/"}" >&2
      return 1
    fi
  done
  doc="$package_root/usr/share/doc/$package/copyright"
  mkdir -p "$(dirname "$doc")"
  {
    printf 'Package: %s\n' "$package"
    if [[ -n "$scope" ]]; then
      printf '\n%s\n' "$scope"
    fi
    for input in "${inputs[@]}"; do
      printf '\nSource notice: %s\n\n' "${input#"$repo_root/"}"
      cat -- "$input"
    done
  } > "$doc"
  chmod 0644 "$doc"
}

write_copyright "$1"

control="$1/DEBIAN"
cat > "$control/preinst.new" <<'GUARD'
#!/bin/sh
set -e
case "$1" in
  install|upgrade)
    inventory="$(dpkg-query -W -f='${Package} ${db:Status-Status}\n')" || {
      echo "Cannot verify prior robot package state" >&2
      exit 1
    }
    printf '%s\n' "$inventory" | awk '
      $1 ~ /^(ros-(melodic|noetic)-xgc2-agilex($|-)|ros-(melodic|noetic)-xgc2-camera-driver$|xgc2-media-edge$)/ && $2 != "not-installed" {
        print "Separate robot migration required for " $1 " (" $2 ")" > "/dev/stderr"
        exit 1
      }'
    ;;
esac
GUARD
if [[ -f "$control/preinst" ]]; then
  # Retain the existing model-specific preinstall step after the state check.
  tail -n +2 "$control/preinst" >> "$control/preinst.new"
fi
chmod 0755 "$control/preinst.new"
mv "$control/preinst.new" "$control/preinst"
dpkg-deb --root-owner-group --build "$1" "$2"
