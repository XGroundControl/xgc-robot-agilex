#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
git diff --check HEAD
for script in .xgc2/scripts/*.sh test/*.sh; do bash -n "$script"; done
python3 tests/check_camera_rules.py
python3 .xgc2/tests/test_manifest_groups.py
python3 tests/check_teleop_bind.py
python3 .xgc2/tests/test_download_isolation.py
python3 .xgc2/tests/test_field_panel_upgrade.py
python3 onboard/ros1/teleop/src/xgc2_onboard_teleop/test/test_layout.py
imu=onboard/ros1/sensors/src/imu/serial_imu
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
c++ -std=c++14 -Wall -Wextra -Werror -I"$imu/src" "$imu/test/decoder.cpp" -o "$work/hi226"
"$work/hi226"
python3 - <<'CHECK'
from pathlib import Path
import xml.etree.ElementTree as ET
files = sorted(Path("onboard/ros1").rglob("package.xml"))
packages = {ET.parse(p).findtext("name"): p for p in files}
assert len(files) == len(packages) == 9
assert set(packages) == {
    "wrp_io", "ugv_sdk", "scout_base", "agilex_onboard_autostart",
    "xgc2_onboard_teleop", "agilex_swarm_ros_bridge", "agilex_onboard_rviz",
    "rslidar_sdk", "serial_imu"
}
for key in ("serial_imu", "agilex_onboard_autostart", "agilex_onboard_rviz",
            "agilex_swarm_ros_bridge", "xgc2_onboard_teleop"):
    assert ET.parse(packages[key]).findtext("license") == "LicenseRef-XGC-NonCommercial-1.0"
motion = ET.parse(packages["agilex_onboard_autostart"].parent / "launch/mocap.launch")
assert [n.get("pkg") for n in motion.findall(".//node")] == ["vrpn_client_ros"]
CHECK
