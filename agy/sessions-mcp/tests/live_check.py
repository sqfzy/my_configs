"""Opt-in live MCP test; creates one AGY conversation and makes two model requests."""

import asyncio
import json
from pathlib import Path

from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client

URL = "http://127.0.0.1:4327/mcp"


async def check():
    async with (
        streamable_http_client(URL) as (reader, writer, _),
        ClientSession(reader, writer) as session,
    ):
        await session.initialize()

        async def tool(name, arguments):
            result = await session.call_tool(name, arguments)
            if result.isError:
                raise RuntimeError(result.content)
            assert result.structuredContent is not None, result
            return result.structuredContent

        tools = await session.list_tools()
        assert len(tools.tools) == 7
        assert (await tool("agy_list_sessions", {"limit": 1}))["total"] > 0
        created = await tool(
            "agy_create_session",
            {"cwd": "/tmp", "model": "gemini-4-neon-high", "mode": "default"},
        )
        assert "configuration_error" not in created, created
        session_id = created["session_id"]
        Path("/tmp/agy-sessions-mcp-live-id").write_text(session_id)
        print("Verification session:", session_id, flush=True)
        await tool(
            "agy_send_message",
            {
                "session_id": session_id,
                "message": "Integration check. Do not use tools or modify files. Remember "
                "the marker AGY_BRIDGE_59 and reply exactly AGY_BRIDGE_59.",
            },
        )

    # Drop the first MCP connection while work is in progress. A new client
    # must still see execution progress and be able to continue the conversation.
    async with (
        streamable_http_client(URL) as (reader, writer, _),
        ClientSession(reader, writer) as session,
    ):
        await session.initialize()

        async def tool(name, arguments):
            result = await session.call_tool(name, arguments)
            if result.isError:
                raise RuntimeError(result.content)
            return result.structuredContent

        async def wait_completed():
            async with asyncio.timeout(90):
                while True:
                    status = await tool("agy_get_status", {"session_id": session_id})
                    if status["status"] in ("completed", "failed", "waiting_for_permission"):
                        assert status["status"] == "completed", status
                        assert status["result"]["stopReason"] == "end_turn", status
                        assert "AGY_BRIDGE_59" in status["assistant_output"], status
                        return
                    await asyncio.sleep(0.5)

        await wait_completed()
        print("PASS work continues after MCP client disconnects", flush=True)
        await tool(
            "agy_send_message",
            {
                "session_id": session_id,
                "message": "Without tools, reply with exactly the marker I asked you to remember.",
            },
        )
        await wait_completed()
        history = await tool("agy_read_session", {"session_id": session_id})
        assert history["total_events"] > 0
        Path("/tmp/agy-sessions-mcp-live-result.json").write_text(
            json.dumps({"session_id": session_id, "events": history["total_events"]})
        )
        print("PASS list/create/send/status/history and follow-up context", flush=True)


if __name__ == "__main__":
    asyncio.run(check())
