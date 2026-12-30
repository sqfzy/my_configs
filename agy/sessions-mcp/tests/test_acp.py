import asyncio
import sys
from pathlib import Path

import pytest
import pytest_asyncio

from agy_sessions_mcp.acp import AcpClient


@pytest_asyncio.fixture
async def client():
    bridge = AcpClient((sys.executable, str(Path(__file__).with_name("fake_acp.py"))))
    await bridge.start()
    try:
        yield bridge
    finally:
        await bridge.close()


async def eventually(predicate):
    async with asyncio.timeout(2):
        while not predicate():
            await asyncio.sleep(0.01)


async def test_out_of_order_replies(client):
    first, second = await asyncio.gather(
        client.call("test/first", {}), client.call("test/second", {})
    )
    assert first == {"value": "first"}
    assert second == {"value": "second"}


async def test_history_replay_and_shared_concurrent_load(client):
    first, second = await asyncio.gather(client.load("saved"), client.load("saved"))
    assert first is second
    assert len(first.events) == 1
    assert first.events[0]["content"]["text"] == "old message"
    assert len(await client.list_sessions(search="SAVED")) == 1
    assert not await client.list_sessions(search="absent")


async def test_permission_is_visible_and_requires_a_valid_explicit_answer(client):
    created = await client.create("/tmp", None, None)
    assert created["session_id"] == "created"
    assert (await client.send("created", "perform work"))["status"] == "running"
    session = client.sessions["created"]
    await eventually(lambda: session.status == "waiting_for_permission")
    assert "permission-1" in client.permissions
    with pytest.raises(ValueError, match="running"):
        await client.send("created", "competing work")
    with pytest.raises(ValueError, match="offered"):
        await client.answer_permission("permission-1", "approve")
    assert not session.task.done()
    await client.answer_permission("permission-1", "reject")
    await asyncio.wait_for(session.task, 2)
    assert session.status == "completed"
    assert not client.permissions
    assert session.events[-1]["content"]["text"] == "rejected"


async def test_cancel_finishes_prompt_and_clears_permissions(client):
    await client.create("/tmp", None, None)
    await client.send("created", "perform work")
    await eventually(lambda: bool(client.permissions))
    await client.cancel("created")
    await asyncio.wait_for(client.sessions["created"].task, 2)
    assert client.sessions["created"].status == "cancelled"
    assert not client.permissions


async def test_disconnect_fails_pending_requests(client):
    with pytest.raises(RuntimeError, match="disconnected"):
        await asyncio.wait_for(client.call("test/disconnect", {}), 2)
    assert not client.pending
