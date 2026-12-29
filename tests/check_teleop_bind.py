#!/usr/bin/env python3
"""Bind the real viewer to a temporary loopback socket without ROS or devices."""
import http.client
import os
from pathlib import Path
import runpy
import threading
from unittest.mock import patch
from xml.etree import ElementTree as ET

base = Path(__file__).resolve().parents[1] / "onboard/ros1"
panel = base / "teleop/src/xgc2_onboard_teleop"
startup = base / "autostart/src/agilex_onboard_autostart"
key = "ONBOARD_TELEOP_BIND"
launch = ET.parse(panel / "launch/teleop.launch")
assert launch.find("arg[@name='bind']").get("default") == "127.0.0.1"
assert launch.find("env[@name='ONBOARD_TELEOP_BIND']").get("value") == "$(arg bind)"
assert key + "=127.0.0.1" in (startup / "config/onboard.env").read_text().splitlines()
assert key + ":-127.0.0.1" in (startup / "scripts/start-onboard-teleop").read_text()
for choice in (None, "127.0.0.2"):
    with patch.dict(os.environ, {"ONBOARD_TELEOP_HTTP_ONLY": "1", "ONBOARD_TELEOP_PORT": "0"}):
        if choice is None:
            os.environ.pop(key, None)
        else:
            os.environ[key] = choice
        runtime = runpy.run_path(str(panel / "scripts/onboard_teleop_node"))
        target = choice or "127.0.0.1"
        assert runtime["BIND"] == target
        with runtime["ThreadedHTTPServer"]((target, 0), runtime["Handler"]) as server:
            host, port = server.socket.getsockname()
            assert host == target and port > 0
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                conn = http.client.HTTPConnection(host, port, timeout=3)
                conn.request("GET", "/api/status")
                reply = conn.getresponse()
                assert reply.status == 200 and reply.read()
                conn.close()
            finally:
                server.shutdown()
                worker.join(5)
                assert not worker.is_alive()
print("Viewer default and explicit bind passed")
