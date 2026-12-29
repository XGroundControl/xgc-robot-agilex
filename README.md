# Scout Mini ROS driver

ROS Melodic on Ubuntu 18.04 and ROS Noetic on Ubuntu 20.04.
Native packages are available for amd64 and arm64.

## Install

Configure the signed XGC package source. Source the ROS installation
for your system, then run

```sh
test -n "$ROS_DISTRO"
sudo apt update
sudo apt install --no-install-recommends "ros-$ROS_DISTRO-xgc-agilex"
```

Configure [HOLD](docs/chassis-hold-contract.md), the vehicle identifier
and local network peers before activating services. The startup package
provides the optional VRPN launch file. Install the VRPN client when
using that input.

No system-wide power, display, clock or journal settings change during
package installation. To apply host defaults explicitly, review the
installed agilex_onboard_autostart/apply-host-defaults script first.

## Optional packages

* HI226 IMU, Helios lidar and RViz use the suffixes -serial-imu,
  -rslidar-sdk and -onboard-rviz on the same package name.
* Capture uses ros-$ROS_DISTRO-xgc-camera-driver. Streaming also
  requires ros-$ROS_DISTRO-xgc-camera-image-pipe and xgc-media-edge.
* The optional -onboard-teleop viewer can send driving commands. Only
  enable it for authorized operators. The default bind address is
  127.0.0.1. To accept remote operators, set ONBOARD_TELEOP_BIND to
  an explicit local interface on a trusted network. Existing local
  overrides remain in /etc/xgc2/agilex/onboard.env.

## Build

Run .xgc2/scripts/build_debs_in_docker.sh for chassis and startup packages.
Use .xgc2/scripts/build_sensor_debs_in_docker.sh for IMU, lidar and RViz.
Both commands accept --image to select a supported ROS image. Build
dependencies are taken from the matching signed Ubuntu suite.

See [NOTICE](NOTICE) for the different component licenses.
