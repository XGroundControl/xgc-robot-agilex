#!/usr/bin/env bash
set -euo pipefail

case "${VARIANT:?}" in plain|sanitized) ;; *) exit 2 ;; esac
work="/scratch/chassis-$VARIANT"
sdk="$work/sdk"
mkdir -m 0700 -- "$work"
bash /repo/test/hold-inputs.sh verify /sdk-debs
mkdir -- "$sdk"
for deb in /sdk-debs/*.deb; do dpkg-deb --extract "$deb" "$sdk"; done
lib="$sdk/usr/lib/$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
hold_cmake="$lib/cmake/xgc_chassis_hold"
test -s "$hold_cmake/xgc_chassis_holdConfig.cmake"
scout_cmake="$sdk/opt/ros/noetic/share/scout_msgs/cmake"
test -s "$scout_cmake/scout_msgsConfig.cmake"

set +u
# shellcheck disable=SC1091
source /opt/ros/noetic/setup.bash
set -u
# The signed SDK and CLI stay unmodified. Instrument only the local consumer.
export CMAKE_PREFIX_PATH="$sdk/opt/ros/noetic:$sdk/usr:$CMAKE_PREFIX_PATH"
export LD_LIBRARY_PATH="$lib:$(clang++-10 -print-resource-dir)/lib/linux:${LD_LIBRARY_PATH:-}"
export PATH="$sdk/usr/bin:$PATH"
flags=()
if [[ "$VARIANT" == sanitized ]]; then
  flags=(-DCMAKE_CXX_FLAGS="-fsanitize=address,undefined -fno-omit-frame-pointer"
         -DCMAKE_SHARED_LINKER_FLAGS="-fsanitize=address,undefined"
         -DCMAKE_EXE_LINKER_FLAGS="-fsanitize=address,undefined -shared-libasan -Wl,-rpath,$(clang++-10 -print-resource-dir)/lib/linux")
fi
mkdir -p "$work/src"
for package in wrp_io ugv_sdk scout_base; do
  ln -s "/repo/onboard/ros1/chassis/src/$package" "$work/src/$package"
done
catkin_make -C "$work" -j"${HOLD_TEST_JOBS:-2}" -DCMAKE_BUILD_TYPE=Debug \
  -Dxgc_chassis_hold_DIR="$hold_cmake" -Dscout_msgs_DIR="$scout_cmake" -DPYTHON_EXECUTABLE=/usr/bin/python3 "${flags[@]}"
set +u
source "$work/devel/setup.bash"
set -u
export PYTHONPATH="$sdk/opt/ros/noetic/lib/python3/dist-packages:${PYTHONPATH:-}"
if [[ "$VARIANT" == sanitized ]]; then
  # The compiler resource directory can contain both i386 and x86_64 libraries.
  node="$work/devel/lib/scout_base/scout_base_node"
  runtime="$(readelf -d "$node" | sed -n 's/.*(NEEDED).*\[\(libclang_rt\.asan-[a-zA-Z0-9_]*\.so\)\].*/\1/p')"
  [[ "$runtime" =~ ^libclang_rt\.asan-[a-zA-Z0-9_]+\.so$ ]]
  SCOUT_TEST_RUNTIME_PRELOAD="$(clang++-10 -print-resource-dir)/lib/linux/$runtime"
  test -s "$SCOUT_TEST_RUNTIME_PRELOAD"
  export SCOUT_TEST_RUNTIME_PRELOAD
  echo "Using $runtime for the Scout test barrier"
fi
cmake -S /repo/test -B "$work/consumer" -Dxgc_chassis_hold_DIR="$hold_cmake" -Dscout_msgs_DIR="$scout_cmake" \
  -DSCOUT_DEVEL_PREFIX="$work/devel" -DPYTHON_EXECUTABLE=/usr/bin/python3 \
  -DCMAKE_BUILD_TYPE=Debug "${flags[@]}"
cmake --build "$work/consumer" --parallel "${HOLD_TEST_JOBS:-2}"
test "$(command -v xgc-hold)" = "$sdk/usr/bin/xgc-hold"
linked=$(ldd "$work/devel/lib/scout_base/scout_base_node")
for needed in libxgc_chassis_hold.so.2 libxgc_chassis_hold_udp.so.2; do
  if ! grep -F "=> $lib/$needed " <<< "$linked"; then
    printf '%s\n' "$linked" >&2
    exit 1
  fi
done
cd "$work/consumer"
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 \
  ctest --output-on-failure
