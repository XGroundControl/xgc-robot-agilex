#!/usr/bin/env bash
set -euo pipefail

ROS_DISTRO="${ROS_DISTRO:-melodic}"
PREFIX="/opt/ros/${ROS_DISTRO}"

test -f /usr/share/xgc2/process-definitions/agilex-mocap-ros1.json
test -f "${PREFIX}/share/agilex_onboard_autostart/launch/mocap.launch"

deb_packages=(
  "libxgc-chassis-hold2"
  "ros-${ROS_DISTRO}-scout-msgs"
  "ros-${ROS_DISTRO}-xgc-agilex"
  "ros-${ROS_DISTRO}-xgc-agilex-wrp-io"
  "ros-${ROS_DISTRO}-xgc-agilex-ugv-sdk"
  "ros-${ROS_DISTRO}-xgc-agilex-scout-base"
  "ros-${ROS_DISTRO}-xgc-agilex-chassis"
  "ros-${ROS_DISTRO}-xgc-agilex-swarm-ros-bridge"
  "ros-${ROS_DISTRO}-xgc-agilex-onboard-autostart"
  "ros-${ROS_DISTRO}-xgc-agilex-onboard-teleop"
  "ros-${ROS_DISTRO}-xgc-scout-description"
)

deb_packages+=("ros-${ROS_DISTRO}-swarm-ros-bridge")

ros_packages=(
  wrp_io
  ugv_sdk
  scout_msgs
  scout_base
  scout_description
  agilex_swarm_ros_bridge
  agilex_onboard_autostart
  xgc2_onboard_teleop
)

for package in "${deb_packages[@]}"; do
  dpkg -s "${package}" >/dev/null
done

for package in libxgc-chassis-hold2; do
  dpkg --compare-versions "$(dpkg-query -W -f='${Version}' "${package}")" ge 0.2.0
done
command -v xgc-hold >/dev/null
# Inspect direct ownership and ELF edges separately. The HOLD transport
# remains installed through its own runtime and is checked by ldd below.
scout_pkg="ros-${ROS_DISTRO}-xgc-agilex-scout-base"
deps="$(dpkg-query -W -f='${Depends}' "$scout_pkg")"
[[ $deps == *libxgc-chassis-hold2* && $deps != *libxgc-xrpc* ]]
node="$PREFIX/lib/scout_base/scout_base_node"
test -x "$node"
direct=$(readelf -d "$node")
[[ $direct == *libxgc_chassis_hold_udp.so* && $direct != *libxgc_xrpc* ]]
set +u
source "${PREFIX}/setup.bash"
set -u

links=$(ldd "$node")
if [[ $links == *"not found"* ]]; then
  printf '%s\n' "$links" >&2
  exit 1
fi

if dpkg -s "ros-${ROS_DISTRO}-xgc2-agilex-scout-msgs" >/dev/null 2>&1; then
  echo "retired fork ros-${ROS_DISTRO}-xgc2-agilex-scout-msgs must not be installed" >&2
  exit 1
fi
if dpkg -s "ros-${ROS_DISTRO}-xgc2-agilex-scout-description" >/dev/null 2>&1; then
  echo "retired fork ros-${ROS_DISTRO}-xgc2-agilex-scout-description must not be installed" >&2
  exit 1
fi

for package in "${ros_packages[@]}"; do
  rospack find "${package}" >/dev/null
  test -f "${PREFIX}/share/${package}/package.xml"
done

test ! -e "${PREFIX}/share/serial_imu/package.xml"
test -f "${PREFIX}/include/wrp_io/async_can.hpp"
test -f "${PREFIX}/lib/libwrp_io.so"
test -f "${PREFIX}/lib/libugv_sdk.so"
test -x "${PREFIX}/lib/scout_base/scout_base_node"
test -f "${PREFIX}/share/scout_description/urdf/scout_visual.urdf"
test ! -d "${PREFIX}/share/scout_description/launch"
test ! -d "${PREFIX}/share/scout_description/maps"
test -f "${PREFIX}/share/agilex_onboard_autostart/launch/description.launch"
test ! -d "${PREFIX}/share/imu_launch"
test ! -d "${PREFIX}/share/scout_bringup"
test -x "${PREFIX}/lib/swarm_ros_bridge/bridge_node"
test -f "${PREFIX}/share/swarm_ros_bridge/launch/test.launch"
test ! -f "${PREFIX}/share/agilex_onboard_autostart/launch/base.launch"
test -f "${PREFIX}/share/agilex_onboard_autostart/launch/imu-hi226.launch"
test -f "${PREFIX}/share/agilex_onboard_autostart/launch/chassis.launch"
test -x "${PREFIX}/lib/agilex_onboard_autostart/apply-host-defaults"
test ! -e "${PREFIX}/lib/agilex_onboard_autostart/start-base"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-chassis"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-imu-hi226"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-swarm-ros-bridge"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-camera"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-media-edge"
grep -Fq 'agilex_onboard_autostart camera.launch' "${PREFIX}/lib/agilex_onboard_autostart/start-camera"
! grep -RE 'xgc_(camera_replay|native_v4l2_rtp|ros_image_rtp)|((camera-media|webrtc|fallback_webrtc[^/]*)\.launch)' \
  "${PREFIX}/lib/agilex_onboard_autostart" "${PREFIX}/share/agilex_onboard_autostart"
python3 - "${PREFIX}/share/agilex_onboard_autostart/config/sources.json" "${ROS_DISTRO}" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    (source,) = json.load(handle)["sources"]
assert source["id"] == "color" and source["kind"] == "pipeline"
assert "controlSocket" not in source
assert (source["width"], source["height"], source["fps"]) == (640, 480, 30)
assert source["frameId"] == "d435_optical_frame"
assert source["rtpListenAddress"] == "127.0.0.1:5004"
assert source["pipeline"]["template"] == "nvv4l2-fdsrc"
assert source["pipeline"]["parameters"]["format"] == "bgr"
assert source["pipeline"]["producer"] == [
    "/opt/ros/" + sys.argv[2] + "/lib/xgc2_camera_driver/xgc2_ros_image_pipe",
    "--topic", "/d435/image_raw", "--format", "bgr8",
]
PY
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-lidar-helios16"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-mocap"
autostart="ros-${ROS_DISTRO}-xgc-agilex-onboard-autostart"
client="ros-${ROS_DISTRO}-vrpn-client-ros"
test "$(dpkg-query -W -f='${Depends}' "$autostart" | grep -oF "$client" || true)" = ""
dpkg-query -W -f='${Recommends}' "$autostart" | tr ',' '\n' | grep -Fx "$client" >/dev/null
grep -Fxq 'RestartPreventExitStatus=78' /lib/systemd/system/xgc2-agilex-mocap.service
if ! rospack find vrpn_client_ros >/dev/null 2>&1; then
  status=0
  output=$(timeout 5 "${PREFIX}/lib/agilex_onboard_autostart/start-mocap" 2>&1) || status=$?
  [[ "$status" == 78 && "$output" == *"$client"* ]]
fi
test -x "${PREFIX}/lib/agilex_onboard_autostart/setup-can0"
test -x "${PREFIX}/lib/agilex_onboard_autostart/wait-device"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-roscore"
test -x "${PREFIX}/lib/agilex_onboard_autostart/wait-roscore"
test -x "${PREFIX}/lib/agilex_onboard_autostart/usb-recover"
test ! -e "${PREFIX}/lib/agilex_onboard_autostart/start-field-panel"
test -x "${PREFIX}/lib/agilex_onboard_autostart/start-onboard-teleop"
test -x "${PREFIX}/lib/xgc2_onboard_teleop/onboard_teleop_node"
test -f "${PREFIX}/share/xgc2_onboard_teleop/web/index.html"
test -f "${PREFIX}/share/xgc2_onboard_teleop/launch/teleop.launch"
test ! -e "${PREFIX}/lib/agilex_onboard_autostart/start-communication"
test ! -e "${PREFIX}/lib/agilex_onboard_autostart/scout_status_to_std"
test -x "${PREFIX}/lib/agilex_swarm_ros_bridge/scout_status_to_std"
test ! -e "${PREFIX}/lib/agilex_swarm_ros_bridge/start-swarm-ros-bridge"
test -f "${PREFIX}/share/agilex_swarm_ros_bridge/launch/swarm.launch"
test ! -f "${PREFIX}/share/agilex_swarm_ros_bridge/config/ros_topics.yaml"
test ! -f "${PREFIX}/share/agilex_onboard_autostart/config/ros_topics.yaml"
test -f "${PREFIX}/share/agilex_onboard_autostart/launch/swarm.launch"
test -f /lib/systemd/system/xgc2-agilex-chassis.service
# The documented key owner must be the chassis service account.
grep -qx 'User=agilex' /lib/systemd/system/xgc2-agilex-chassis.service
test -f /lib/systemd/system/xgc2-agilex-roscore.service
test -f /lib/systemd/system/xgc2-agilex-usb-recover@.service
test ! -e /lib/systemd/system/xgc2-field-panel.service
test -f /lib/systemd/system/xgc2-agilex-onboard-teleop.service
test -f /lib/systemd/system/xgc2-agilex-imu-hi226.service
test -f /lib/systemd/system/xgc2-agilex-swarm-ros-bridge.service
test -f /lib/systemd/system/xgc2-agilex-camera.service
test -f /lib/systemd/system/xgc2-agilex-media-edge.service
test -f /lib/systemd/system/xgc2-agilex-lidar-helios16.service
test -f /lib/systemd/system/xgc2-agilex-mocap.service
test ! -f /lib/systemd/system/xgc2-agilex-base.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-chassis.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-roscore.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-imu-hi226.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-swarm-ros-bridge.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-camera.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-media-edge.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-lidar-helios16.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-mocap.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-field-panel.service
test ! -e /etc/systemd/system/multi-user.target.wants/xgc2-agilex-onboard-teleop.service
test ! -f /lib/systemd/system/xgc2-agilex-onboard.target
test ! -f /lib/systemd/system/xgc2-roscore.service
test ! -f /lib/systemd/system/xgc2-agilex-boot-settle.service
test ! -f /lib/systemd/system/xgc2-agilex-can0.service
test ! -f /lib/systemd/system/xgc2-agilex-communication.service
test ! -f /etc/udev/rules.d/99-xgc2-agilex-imu.rules
test -f /etc/udev/rules.d/99-xgc2-agilex-usb-recover.rules
test -f /etc/xgc2/agilex/onboard.env
grep -q '^MOCAP_RIGID_BODY=' /etc/xgc2/agilex/onboard.env
grep -q '^VRPN_SERVER=' /etc/xgc2/agilex/onboard.env
! grep -E '^Environment=' /lib/systemd/system/xgc2-agilex-*.service
! grep -E '^Environment=' /lib/systemd/system/xgc2-agilex-onboard-teleop.service
grep -q 'EnvironmentFile=-/etc/xgc2/agilex/onboard.env' /lib/systemd/system/xgc2-agilex-chassis.service
grep -q 'EnvironmentFile=-/etc/xgc2/agilex/onboard.env' /lib/systemd/system/xgc2-agilex-roscore.service
grep -q 'EnvironmentFile=-/etc/xgc2/agilex/onboard.env' /lib/systemd/system/xgc2-agilex-mocap.service
grep -q 'EnvironmentFile=-/etc/xgc2/agilex/onboard.env' /lib/systemd/system/xgc2-agilex-media-edge.service
grep -qx 'RuntimeDirectoryMode=0700' /lib/systemd/system/xgc2-agilex-media-edge.service
grep -qx 'After=network-online.target xgc2-agilex-camera.service' /lib/systemd/system/xgc2-agilex-media-edge.service
! grep -q '^ExecStartPre=' /lib/systemd/system/xgc2-agilex-media-edge.service
grep -Fq '/usr/lib/xgc2-media-edge/prepare-runtime' "${PREFIX}/lib/agilex_onboard_autostart/start-media-edge"
for flag in target-id rpc-socket mediamtx-runtime-dir pipeline-runtime-dir; do
  grep -Fq -- "--${flag}" "${PREFIX}/lib/agilex_onboard_autostart/start-media-edge"
done
grep -q 'roslaunch --wait' "${PREFIX}/lib/agilex_onboard_autostart/start-chassis"
grep -q 'required="true"' "${PREFIX}/share/scout_base/launch/scout_mini_base.launch"
test ! -e /etc/xgc2/agilex/swarm_ros_bridge/ros_topics.yaml

# Field yaml is written by configure network, not packaged. roslaunch --files
# still loads rosparam, so CI uses a throwaway stub.
bridge_stub="$(mktemp)"
cat >"${bridge_stub}" <<'YAML'
send_topics: []
recv_topics: []
YAML

roslaunch --files agilex_onboard_autostart imu-hi226.launch >/dev/null
roslaunch --files agilex_onboard_autostart chassis.launch robot_id:=launch-validation >/dev/null
roslaunch --files agilex_swarm_ros_bridge swarm.launch "config:=${bridge_stub}" >/dev/null
roslaunch --files agilex_onboard_autostart swarm.launch "config:=${bridge_stub}" >/dev/null
roslaunch --files xgc2_onboard_teleop teleop.launch >/dev/null
rm -f -- "${bridge_stub}"

echo "Installed AgileX chassis ROS1 package checks passed"

test -f /etc/udev/rules.d/99-xgc2-agilex-d435-color.rules
grep -Fq 'ENV{ID_USB_INTERFACE_NUM}=="03"' /etc/udev/rules.d/99-xgc2-agilex-d435-color.rules
grep -Fq '/dev/xgc2-d435-color' "${PREFIX}/share/agilex_onboard_autostart/launch/camera.launch"
grep -Fq 'name="pixel_format" value="yuyv"' "${PREFIX}/share/agilex_onboard_autostart/launch/camera.launch"
