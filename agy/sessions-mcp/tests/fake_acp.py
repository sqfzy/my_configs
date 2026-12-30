"""Small ACP peer to exercise the real subprocess transport without model requests."""

import json
import sys


def send(message):
    print(json.dumps({"jsonrpc": "2.0", **message}), flush=True)


prompt_id = None
delayed = None
for line in sys.stdin:
    request = json.loads(line)
    method = request.get("method")
    request_id = request.get("id")
    if method == "initialize":
        result = {"protocolVersion": 1}
    elif method == "session/list":
        result = {"sessions": [{"sessionId": "saved", "cwd": "/tmp", "title": "Saved work"}]}
    elif method == "session/load":
        send(
            {
                "method": "session/update",
                "params": {
                    "sessionId": "saved",
                    "update": {
                        "sessionUpdate": "agent_message_chunk",
                        "content": {"type": "text", "text": "old message"},
                    },
                },
            }
        )
        result = {"sessionId": "saved"}
    elif method == "session/new":
        result = {
            "sessionId": "created",
            "models": {"currentModelId": "default"},
            "modes": {"currentModeId": "default"},
        }
    elif method == "session/prompt":
        prompt_id = request_id
        session_id = request["params"]["sessionId"]
        send(
            {
                "id": "permission-1",
                "method": "session/request_permission",
                "params": {
                    "sessionId": session_id,
                    "toolCall": {"toolCallId": "tool-1", "title": "Run command"},
                    "options": [{"optionId": "reject", "kind": "reject_once", "name": "Reject"}],
                },
            }
        )
        continue
    elif method == "session/cancel":
        send({"id": prompt_id, "result": {"stopReason": "cancelled"}})
        continue
    elif method == "test/first":
        delayed = request_id
        continue
    elif method == "test/second":
        send({"id": request_id, "result": {"value": "second"}})
        send({"id": delayed, "result": {"value": "first"}})
        continue
    elif method == "test/disconnect":
        break
    elif "result" in request:
        assert request["result"]["outcome"]["optionId"] == "reject"
        send(
            {
                "method": "session/update",
                "params": {
                    "sessionId": session_id,
                    "update": {
                        "sessionUpdate": "agent_message_chunk",
                        "content": {"type": "text", "text": "rejected"},
                    },
                },
            }
        )
        send({"id": prompt_id, "result": {"stopReason": "end_turn"}})
        continue
    else:
        send({"id": request_id, "error": {"code": -32601, "message": "unknown"}})
        continue
    send({"id": request_id, "result": result})
