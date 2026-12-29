#!/usr/bin/env bash
set -euo pipefail

INSTALL_ROOT=""
OUTPUT_DIR=""
ROS_DISTRO="${ROS_DISTRO:-melodic}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PACKAGE_VERSION="$(awk -F': *' '/^version:/ {print $2; exit}' "${REPO_ROOT}/.xgc2/product.yml")"
if [[ -z "${PACKAGE_VERSION}" ]]; then
  echo "missing product version in .xgc2/product.yml" >&2
  exit 1
fi

ros_package_xml() {
  local ros_pkg="$1"
  local package_xml
  package_xml="$(find \
    "${REPO_ROOT}/onboard/ros1/chassis/src" \
    "${REPO_ROOT}/onboard/ros1/communication/src" \
    "${REPO_ROOT}/onboard/ros1/autostart/src" \
    "${REPO_ROOT}/onboard/ros1/teleop/src" \
    -type f \
    -path "*/${ros_pkg}/package.xml" \
    -print | sort | head -n 1)"
  if [[ -z "${package_xml}" ]]; then
    echo "missing package.xml for ${ros_pkg}" >&2
    exit 1
  fi
  printf '%s\n' "${package_xml}"
}

ros_package_version() {
  local ros_pkg="$1"
  sed -n 's:.*<version>\(.*\)</version>.*:\1:p' \
    "$(ros_package_xml "${ros_pkg}")" | head -n 1
}

deb_version() {
  local ros_pkg="$1"
  if [[ -z "$(ros_package_version "${ros_pkg}")" ]]; then
    echo "missing package.xml version for ${ros_pkg}" >&2
    exit 1
  fi
  printf '%s\n' "${PACKAGE_VERSION}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-root)
      INSTALL_ROOT="$2"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "${INSTALL_ROOT}" || -z "${OUTPUT_DIR}" ]]; then
  echo "--install-root and --output-dir are required" >&2
  exit 1
fi

ARCH="$(dpkg --print-architecture)"
PREFIX="/opt/ros/${ROS_DISTRO}"
PREFIX_ROOT="${INSTALL_ROOT}${PREFIX}"
BUILD_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "${BUILD_DIR}"
}
trap cleanup EXIT

mkdir -p "${OUTPUT_DIR}"
rm -f "${OUTPUT_DIR}/ros-${ROS_DISTRO}-xgc-agilex-"*.deb "${OUTPUT_DIR}/ros-${ROS_DISTRO}-xgc-agilex_"*.deb

copy_path() {
  local src="$1"
  local dst_root="$2"
  if [[ -e "${src}" ]]; then
    mkdir -p "${dst_root}$(dirname "${src#${INSTALL_ROOT}}")"
    cp -a "${src}" "${dst_root}${src#${INSTALL_ROOT}}"
  fi
}

copy_glob() {
  local dst_root="$1"
  shift
  local pattern
  local src
  shopt -s nullglob
  for pattern in "$@"; do
    for src in ${pattern}; do
      copy_path "${src}" "${dst_root}"
    done
  done
  shopt -u nullglob
}

copy_ros_package_paths() {
  local ros_pkg="$1"
  local pkg_root="$2"

  copy_path "${PREFIX_ROOT}/share/${ros_pkg}" "${pkg_root}"
  copy_path "${PREFIX_ROOT}/lib/${ros_pkg}" "${pkg_root}"
  copy_path "${PREFIX_ROOT}/include/${ros_pkg}" "${pkg_root}"
  copy_glob "${pkg_root}" "${PREFIX_ROOT}"/lib/python*/dist-packages/"${ros_pkg}"
  copy_path "${PREFIX_ROOT}/share/common-lisp/ros/${ros_pkg}" "${pkg_root}"
  copy_path "${PREFIX_ROOT}/share/gennodejs/ros/${ros_pkg}" "${pkg_root}"
  copy_path "${PREFIX_ROOT}/share/roseus/ros/${ros_pkg}" "${pkg_root}"
}

write_control() {
  local pkg_root="$1"
  local deb_pkg="$2"
  local version="$3"
  local depends="$4"
  local description="$5"
  local recommends="${6:-}"

  mkdir -p "${pkg_root}/DEBIAN"
  {
    cat <<EOF
Package: ${deb_pkg}
Version: ${version}
Section: misc
Priority: optional
Architecture: ${ARCH}
Maintainer: XGroundControl Maintainers <apt@xgroundcontrol.com>
Depends: ${depends}
EOF
    if [[ -n "${recommends}" ]]; then
      printf 'Recommends: %s\n' "${recommends}"
    fi
    cat <<EOF
Description: ${description}
 AgileX onboard runtime for ROS ${ROS_DISTRO}.
EOF
  } > "${pkg_root}/DEBIAN/control"
}

write_readme() {
  local pkg_root="$1"
  local deb_pkg="$2"
  local ros_pkg="$3"
  local version="$4"

  mkdir -p "${pkg_root}/usr/share/doc/${deb_pkg}"
  cat > "${pkg_root}/usr/share/doc/${deb_pkg}/README" <<EOF
${deb_pkg}

ROS package:
  ${ros_pkg}

Version:
  ${version}

Install prefix:
  ${PREFIX}
EOF
}

build_deb() {
  local deb_pkg="$1"
  local ros_pkg="$2"
  local depends="$3"
  local description="$4"
  shift 4

  local pkg_root="${BUILD_DIR}/${deb_pkg}"
  local version
  version="$(deb_version "${ros_pkg}")"
  mkdir -p "${pkg_root}"

  copy_ros_package_paths "${ros_pkg}" "${pkg_root}"

  local extra
  for extra in "$@"; do
    copy_glob "${pkg_root}" "${PREFIX_ROOT}/${extra}"
  done

  if [[ ! -e "${pkg_root}${PREFIX}/share/${ros_pkg}/package.xml" ]]; then
    echo "missing installed package.xml for ${ros_pkg}" >&2
    exit 1
  fi

  write_control "${pkg_root}" "${deb_pkg}" "${version}" "${depends}" "${description}"
  write_readme "${pkg_root}" "${deb_pkg}" "${ros_pkg}" "${version}"

  find "${pkg_root}" -type d -exec chmod 0755 {} +
  chmod 0755 "${pkg_root}/DEBIAN"
  chmod 0644 "${pkg_root}/DEBIAN/control"
  chmod 0644 "${pkg_root}/usr/share/doc/${deb_pkg}/README"

  bash "$SCRIPT_DIR/build_guarded_deb.sh" "${pkg_root}" "${OUTPUT_DIR}/${deb_pkg}_${version}_${ARCH}.deb" >/dev/null
}

build_autostart_deb() {
  local deb_pkg="ros-${ROS_DISTRO}-xgc-agilex-onboard-autostart"
  local ros_pkg="agilex_onboard_autostart"
  local version
  local media_edge_dependency="xgc-media-edge (>= 0.7.0-1~focal)"
  if [[ "${ROS_DISTRO}" == "melodic" ]]; then
    media_edge_dependency="xgc-media-edge (>= 0.7.0-1~bionic)"
  fi
  local pkg_root="${BUILD_DIR}/${deb_pkg}"
  version="$(deb_version "${ros_pkg}")"

  mkdir -p "${pkg_root}"
  copy_ros_package_paths "${ros_pkg}" "${pkg_root}"

  install -D -m 0644 "${REPO_ROOT}/process-definitions/agilex-mocap-ros1.json" \
    "${pkg_root}/usr/share/xgc2/process-definitions/agilex-mocap-ros1.json"
  test -s "${pkg_root}${PREFIX}/share/${ros_pkg}/launch/mocap.launch"

  if [[ ! -e "${pkg_root}${PREFIX}/share/${ros_pkg}/package.xml" ]]; then
    echo "missing installed package.xml for ${ros_pkg}" >&2
    exit 1
  fi

  mkdir -p \
    "${pkg_root}/etc/xgc2/agilex" \
    "${pkg_root}/etc/udev/rules.d" \
    "${pkg_root}/lib/systemd/system"

  cp -a "${PREFIX_ROOT}/share/${ros_pkg}/config/onboard.env" \
    "${pkg_root}/etc/xgc2/agilex/onboard.env"
  sed -i -e "s|/opt/ros/melodic/|/opt/ros/${ROS_DISTRO}/|g" \
    "${pkg_root}${PREFIX}/share/${ros_pkg}/config/sources.json"
  cp -a "${PREFIX_ROOT}/share/${ros_pkg}/systemd/"* \
    "${pkg_root}/lib/systemd/system/"
  if [[ -f "${PREFIX_ROOT}/share/${ros_pkg}/udev/99-xgc2-agilex-usb-recover.rules" ]]; then
    cp -a "${PREFIX_ROOT}/share/${ros_pkg}/udev/99-xgc2-agilex-usb-recover.rules" \
      "${pkg_root}/etc/udev/rules.d/99-xgc2-agilex-usb-recover.rules"
  fi
  install -m 0644 "${PREFIX_ROOT}/share/${ros_pkg}/udev/99-xgc2-agilex-d435-color.rules" \
    "${pkg_root}/etc/udev/rules.d/99-xgc2-agilex-d435-color.rules"
  sed -i \
    -e "s|/opt/ros/melodic|/opt/ros/${ROS_DISTRO}|g" \
    -e "s|ROS_DISTRO=melodic|ROS_DISTRO=${ROS_DISTRO}|g" \
    "${pkg_root}/lib/systemd/system/"* \
    "${pkg_root}/etc/xgc2/agilex/onboard.env"

  write_control \
    "${pkg_root}" \
    "${deb_pkg}" \
    "${version}" \
    "iproute2, udev, ros-${ROS_DISTRO}-rosgraph, ros-${ROS_DISTRO}-roslaunch, ros-${ROS_DISTRO}-joint-state-publisher, ros-${ROS_DISTRO}-robot-state-publisher, ros-${ROS_DISTRO}-xgc-scout-description, ros-${ROS_DISTRO}-xgc-agilex-swarm-ros-bridge (>= $(deb_version agilex_swarm_ros_bridge)), ros-${ROS_DISTRO}-xgc-agilex-wrp-io (>= $(deb_version wrp_io)), ros-${ROS_DISTRO}-xgc-agilex-ugv-sdk (>= $(deb_version ugv_sdk)), ros-${ROS_DISTRO}-xgc-agilex-scout-base (>= $(deb_version scout_base))" \
    "Unified AgileX systemd manager (install-only; does not enable or start any unit)" \
    "ros-${ROS_DISTRO}-vrpn-client-ros, ros-${ROS_DISTRO}-xgc-agilex-serial-imu, ros-${ROS_DISTRO}-xgc-camera-driver (>= 0.4.0-1), ${media_edge_dependency}, gstreamer1.0-tools, gstreamer1.0-plugins-good, gstreamer1.0-plugins-ugly"
  write_readme "${pkg_root}" "${deb_pkg}" "${ros_pkg}" "${version}"

  cat > "${pkg_root}/DEBIAN/conffiles" <<EOF
/etc/xgc2/agilex/onboard.env
EOF

  cat > "${pkg_root}/DEBIAN/preinst" <<'EOF'
#!/bin/sh
set -e

if [ "$1" = "upgrade" ] && command -v systemctl >/dev/null 2>&1; then
  # The old unit is still installed here; stop it and remove its enable links
  # before dpkg removes the retired unit and launcher during unpack.
  systemctl stop xgc2-field-panel.service >/dev/null 2>&1 || true
  systemctl disable xgc2-field-panel.service >/dev/null 2>&1 || true
fi

exit 0
EOF

  cat > "${pkg_root}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e

if [ "$1" = "configure" ]; then
  if id agilex >/dev/null 2>&1 && ! id -nG agilex | tr ' ' '\n' | grep -qx dialout; then
    usermod -aG dialout agilex
  fi

  if command -v systemctl >/dev/null 2>&1; then
    # Also finish retirement after an interrupted upgrade. No retained unit
    # is stopped by this cleanup.
    systemctl stop xgc2-field-panel.service >/dev/null 2>&1 || true
    systemctl disable xgc2-field-panel.service >/dev/null 2>&1 || true
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  if [ -z "${2:-}" ] && command -v udevadm >/dev/null 2>&1; then
    udevadm control --reload-rules >/dev/null 2>&1 || true
    udevadm trigger --action=change --subsystem-match=video4linux --property-match=ID_MODEL_ID=0b07 >/dev/null 2>&1 || true
  fi
fi

exit 0
EOF

  cat > "${pkg_root}/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e

# Never disable units during remove/deconfigure: a package rename or transition
# (ros-*-xgc2-agilex-* -> ros-*-xgc-agilex-*) runs old-prerm remove while a
# replacement package takes ownership of the same systemd units. Only stop
# non-core experiment/retired units on live systemd remove.
if [ "$1" = "remove" ] && [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
  for unit in \
    xgc2-field-panel.service \
    xgc2-agilex-onboard-teleop.service \
    xgc2-agilex-camera.service \
    xgc2-agilex-media-edge.service \
    xgc2-agilex-lidar.service \
    xgc2-agilex-lidar-helios16.service \
    xgc2-agilex-mocap.service; do
    systemctl stop "${unit}" >/dev/null 2>&1 || true
  done
fi

exit 0
EOF

  cat > "${pkg_root}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e

if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  if [ "$1" = "purge" ]; then
    for unit in \
      xgc2-agilex-chassis.service \
      xgc2-agilex-roscore.service \
      xgc2-field-panel.service \
      xgc2-agilex-onboard-teleop.service \
      xgc2-agilex-imu.service \
      xgc2-agilex-imu-hi226.service \
      xgc2-agilex-base.service \
      xgc2-agilex-communication.service \
      xgc2-agilex-swarm-ros-bridge.service \
      xgc2-agilex-camera.service \
      xgc2-agilex-media-edge.service \
      xgc2-agilex-lidar.service \
      xgc2-agilex-lidar-helios16.service \
      xgc2-agilex-mocap.service; do
      # Preserve local overrides, masks and usr-merged installations.
      for dir in /etc/systemd/system /run/systemd/system /usr/local/lib/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
        if [ -e "$dir/$unit" ] || [ -L "$dir/$unit" ]; then
          continue 2
        fi
      done
      # Clean only a confirmed orphan. dpkg-query returns 1 for no match.
      if dpkg-query -S "/lib/systemd/system/$unit" "/usr/lib/systemd/system/$unit" >/dev/null 2>&1; then
        continue
      elif [ "$?" -ne 1 ]; then
        continue
      fi
      systemctl disable "$unit" >/dev/null 2>&1 || true
      # Some systemd versions refuse to disable an already uninstalled unit.
      # Only drop dangling enable links that still target this vendor unit.
      for link in /etc/systemd/system/*.wants/"$unit" /etc/systemd/system/*.requires/"$unit"; do
        [ -L "$link" ] && [ ! -e "$link" ] || continue
        case "$(readlink "$link")" in
          /lib/systemd/system/"$unit"|/usr/lib/systemd/system/"$unit") rm -f -- "$link" ;;
        esac
      done
    done
  fi
fi

exit 0
EOF

  find "${pkg_root}" -type d -exec chmod 0755 {} +
  chmod 0755 "${pkg_root}/DEBIAN"
  chmod 0644 "${pkg_root}/DEBIAN/control" "${pkg_root}/DEBIAN/conffiles"
  chmod 0755 "${pkg_root}/DEBIAN/preinst" "${pkg_root}/DEBIAN/postinst" "${pkg_root}/DEBIAN/prerm" "${pkg_root}/DEBIAN/postrm"
  chmod 0644 "${pkg_root}/usr/share/doc/${deb_pkg}/README"
  find "${pkg_root}/lib/systemd/system" -type f -exec chmod 0644 {} +
  if [[ -f "${pkg_root}/etc/udev/rules.d/99-xgc2-agilex-usb-recover.rules" ]]; then
    chmod 0644 "${pkg_root}/etc/udev/rules.d/99-xgc2-agilex-usb-recover.rules"
  fi
  chmod 0644 "${pkg_root}/etc/xgc2/agilex/onboard.env"

  bash "$SCRIPT_DIR/build_guarded_deb.sh" "${pkg_root}" "${OUTPUT_DIR}/${deb_pkg}_${version}_${ARCH}.deb" >/dev/null
}

build_meta_deb() {
  local deb_pkg="ros-${ROS_DISTRO}-xgc-agilex"
  local version="${PACKAGE_VERSION}"
  local pkg_root="${BUILD_DIR}/${deb_pkg}"

  mkdir -p "${pkg_root}/usr/share/doc/${deb_pkg}"
  write_control \
    "${pkg_root}" \
    "${deb_pkg}" \
    "${version}" \
    "ros-${ROS_DISTRO}-xgc-agilex-onboard-autostart (>= ${version})" \
    "Scout Mini chassis and communications services" \
    "ros-${ROS_DISTRO}-xgc-agilex-serial-imu, ros-${ROS_DISTRO}-xgc-agilex-rslidar-sdk, ros-${ROS_DISTRO}-xgc-agilex-onboard-rviz"

  cat > "${pkg_root}/usr/share/doc/${deb_pkg}/README" <<EOF
${deb_pkg}

Install this meta package on the vehicle. Autostart owns the units.
No unit is enabled or started. Enable only the chassis at boot.
Mocap, IMU, camera, lidar, and the swarm bridge stay install-only.

  sudo apt-get install ${deb_pkg}
  sudo systemctl enable xgc2-agilex-chassis.service
  # sudo apt-get install ros-${ROS_DISTRO}-xgc-agilex-serial-imu
EOF

  find "${pkg_root}" -type d -exec chmod 0755 {} +
  chmod 0755 "${pkg_root}/DEBIAN"
  chmod 0644 "${pkg_root}/DEBIAN/control"
  chmod 0644 "${pkg_root}/usr/share/doc/${deb_pkg}/README"

  bash "$SCRIPT_DIR/build_guarded_deb.sh" "${pkg_root}" "${OUTPUT_DIR}/${deb_pkg}_${version}_${ARCH}.deb" >/dev/null
}

build_deb \
  "ros-${ROS_DISTRO}-xgc-agilex-wrp-io" \
  "wrp_io" \
  "ros-${ROS_DISTRO}-catkin" \
  "Weston Robot Platform IO library from the vehicle tree" \
  "lib/libwrp_io.*" \
  "include/asio" \
  "include/asio.hpp"

wrp_io_dep="ros-${ROS_DISTRO}-xgc-agilex-wrp-io (>= $(deb_version wrp_io))"

build_deb \
  "ros-${ROS_DISTRO}-xgc-agilex-ugv-sdk" \
  "ugv_sdk" \
  "ros-${ROS_DISTRO}-catkin, ${wrp_io_dep}" \
  "AgileX vehicle SDK" \
  "lib/libugv_sdk.*"

scout_msgs_dep="ros-${ROS_DISTRO}-scout-msgs (>= 1.5.0-1)"
ugv_sdk_dep="ros-${ROS_DISTRO}-xgc-agilex-ugv-sdk (>= $(deb_version ugv_sdk))"

build_deb \
  "ros-${ROS_DISTRO}-xgc-agilex-scout-base" \
  "scout_base" \
  "ros-${ROS_DISTRO}-geometry-msgs, ros-${ROS_DISTRO}-nav-msgs, ros-${ROS_DISTRO}-roscpp, ros-${ROS_DISTRO}-sensor-msgs, ros-${ROS_DISTRO}-tf, ros-${ROS_DISTRO}-tf2, ros-${ROS_DISTRO}-tf2-ros, ros-${ROS_DISTRO}-topic-tools, ${scout_msgs_dep}, ${ugv_sdk_dep}, libxgc-chassis-hold2 (>= 0.2.0)" \
  "Scout Mini chassis driver from the vehicle tree" \
  "lib/libscout_messenger.*"

build_communication_deb() {
  local deb_pkg="ros-${ROS_DISTRO}-xgc-agilex-swarm-ros-bridge"
  local ros_pkg="agilex_swarm_ros_bridge"
  local version
  local pkg_root="${BUILD_DIR}/${deb_pkg}"
  version="$(deb_version "${ros_pkg}")"

  mkdir -p "${pkg_root}"
  copy_ros_package_paths "${ros_pkg}" "${pkg_root}"

  if [[ ! -e "${pkg_root}${PREFIX}/share/${ros_pkg}/package.xml" ]]; then
    echo "missing installed package.xml for ${ros_pkg}" >&2
    exit 1
  fi
  if [[ -e "${PREFIX_ROOT}/share/${ros_pkg}/config/ros_topics.yaml" ]]; then
    echo "vehicle swarm YAML must not ship in ${ros_pkg}; configure-network writes /etc" >&2
    exit 1
  fi

  # Both supported distributions use the public XGC1 bridge.
  local comm_depends="ros-${ROS_DISTRO}-geometry-msgs, ros-${ROS_DISTRO}-roscpp, ros-${ROS_DISTRO}-roslaunch, ros-${ROS_DISTRO}-std-msgs, ${scout_msgs_dep}, ros-${ROS_DISTRO}-swarm-ros-bridge"

  write_control \
    "${pkg_root}" \
    "${deb_pkg}" \
    "${version}" \
    "${comm_depends}" \
    "ScoutStatus relay and launch for the official swarm_ros_bridge; field yaml is written by configure-network"
  write_readme "${pkg_root}" "${deb_pkg}" "${ros_pkg}" "${version}"

  find "${pkg_root}" -type d -exec chmod 0755 {} +
  chmod 0755 "${pkg_root}/DEBIAN"
  chmod 0644 "${pkg_root}/DEBIAN/control"
  chmod 0644 "${pkg_root}/usr/share/doc/${deb_pkg}/README"

  bash "$SCRIPT_DIR/build_guarded_deb.sh" "${pkg_root}" "${OUTPUT_DIR}/${deb_pkg}_${version}_${ARCH}.deb" >/dev/null
}

build_chassis_deb() {
  local deb_pkg="ros-${ROS_DISTRO}-xgc-agilex-chassis"
  local version="${PACKAGE_VERSION}"
  local pkg_root="${BUILD_DIR}/${deb_pkg}"

  mkdir -p "${pkg_root}/usr/share/doc/${deb_pkg}"
  write_control \
    "${pkg_root}" \
    "${deb_pkg}" \
    "${version}" \
    "ros-${ROS_DISTRO}-xgc-agilex-wrp-io (>= $(deb_version wrp_io)), ros-${ROS_DISTRO}-xgc-agilex-ugv-sdk (>= $(deb_version ugv_sdk)), ros-${ROS_DISTRO}-xgc-agilex-scout-base (>= $(deb_version scout_base)), ros-${ROS_DISTRO}-xgc-scout-description" \
    "Scout Mini chassis and robot model"

  cat > "${pkg_root}/usr/share/doc/${deb_pkg}/README" <<EOF
${deb_pkg}

Chassis stack. Does not pull serial_imu. Autostart stays install-only.

  sudo apt-get install ${deb_pkg}
  sudo apt-get install ros-${ROS_DISTRO}-xgc-agilex-onboard-autostart
  # sudo systemctl enable xgc2-agilex-chassis.service
EOF

  find "${pkg_root}" -type d -exec chmod 0755 {} +
  chmod 0755 "${pkg_root}/DEBIAN"
  chmod 0644 "${pkg_root}/DEBIAN/control"
  chmod 0644 "${pkg_root}/usr/share/doc/${deb_pkg}/README"

  bash "$SCRIPT_DIR/build_guarded_deb.sh" "${pkg_root}" "${OUTPUT_DIR}/${deb_pkg}_${version}_${ARCH}.deb" >/dev/null
}

build_communication_deb
build_autostart_deb
build_chassis_deb
build_meta_deb

build_deb \
  "ros-${ROS_DISTRO}-xgc-agilex-onboard-teleop" \
  "xgc2_onboard_teleop" \
  "ros-${ROS_DISTRO}-geometry-msgs, ros-${ROS_DISTRO}-roslaunch, ros-${ROS_DISTRO}-rospy, ros-${ROS_DISTRO}-sensor-msgs, ros-${ROS_DISTRO}-std-msgs" \
  "Optional onboard camera viewer and dual-page teleop"

find "${OUTPUT_DIR}" -maxdepth 1 -type f -name "ros-${ROS_DISTRO}-xgc-agilex*.deb" -print | sort
