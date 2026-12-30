import sys
import time
from pathlib import Path

from starlette.testclient import TestClient

from agy_sessions_mcp import server
from agy_sessions_mcp.acp import AcpClient


def test_stateless_http_requests_share_one_acp_session_and_background_task(monkeypatch):
    bridge = AcpClient((sys.executable, str(Path(__file__).with_name("fake_acp.py"))))
    monkeypatch.setattr(server, "bridge", bridge)
    headers = {"Accept": "application/json, text/event-stream"}
    request_id = 0
    with TestClient(server.create_app(), base_url="http://127.0.0.1:4327") as http:

        def tool(name, arguments):
            nonlocal request_id
            request_id += 1
            response = http.post(
                "/mcp",
                headers=headers,
                json={
                    "jsonrpc": "2.0",
                    "id": request_id,
                    "method": "tools/call",
                    "params": {"name": name, "arguments": arguments},
                },
            )
            assert response.status_code == 200, response.text
            result = response.json()["result"]
            assert not result.get("isError"), result
            return result["structuredContent"]

        created = tool("agy_create_session", {"cwd": "/tmp"})
        assert created["session_id"] == "created"
        process_id = bridge.process.pid
        tool("agy_send_message", {"session_id": "created", "message": "test"})
        status = tool("agy_get_status", {"session_id": "created"})
        assert status["status"] == "waiting_for_permission"
        permission = status["pending_permissions"][0]
        tool(
            "agy_respond_permission",
            {"request_id": permission["request_id"], "option_id": "reject"},
        )
        for _ in range(50):
            status = tool("agy_get_status", {"session_id": "created"})
            if status["status"] == "completed":
                break
            time.sleep(0.01)
        assert status["status"] == "completed"
        assert status["assistant_output"] == "rejected"
        assert bridge.process.pid == process_id
    assert bridge.process.returncode is not None
