from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated, Any

import uvicorn
from mcp.server.fastmcp import Context, FastMCP
from pydantic import Field

from .acp import AcpClient

bridge = AcpClient()


@asynccontextmanager
async def lifespan(server: FastMCP):
    # Stateless MCP creates a protocol lifespan per request. The ACP connection
    # belongs to the HTTP process so sessions and tasks survive those requests.
    yield bridge


mcp = FastMCP(
    "agy-sessions",
    instructions=(
        "Control local Antigravity conversations. Send returns immediately; poll status for the "
        "outcome. Messages are real user requests to AGY and may edit files or run commands. "
        "Only delegate tasks authorized by the user. Permission requests require an explicit "
        "choice; do not approve requests automatically. Do not bounce the same task repeatedly "
        "between AGY and Codex. Sessions use the current AGY login."
    ),
    lifespan=lifespan,
    host="127.0.0.1",
    port=4327,
    stateless_http=True,
    json_response=True,
)


def client(context: Context) -> AcpClient:
    return context.request_context.lifespan_context


@mcp.tool(annotations={"readOnlyHint": True})
async def agy_list_sessions(
    ctx: Context,
    search: str | None = None,
    cwd: str | None = None,
    offset: Annotated[int, Field(ge=0)] = 0,
    limit: Annotated[int, Field(ge=1, le=100)] = 20,
) -> dict[str, Any]:
    """List AGY conversations by latest activity; search matches title substrings, ignoring case."""
    sessions = await client(ctx).list_sessions(str(Path(cwd).resolve()) if cwd else None, search)
    end = offset + limit
    return {
        "sessions": sessions[offset:end],
        "total": len(sessions),
        "next_offset": end if end < len(sessions) else None,
    }


@mcp.tool(annotations={"readOnlyHint": True})
async def agy_read_session(
    ctx: Context,
    session_id: str,
    offset: Annotated[int, Field(ge=0)] = 0,
    limit: Annotated[int, Field(ge=1, le=500)] = 100,
) -> dict[str, Any]:
    """Load saved history through ACP and read conversation events oldest first. Updates may be
    text chunks rather than complete messages. Loading does not start generation. Session
    history stays on disk; this bridge never reads or changes AGY's SQLite schema directly.
    """
    session = await client(ctx).load(session_id)
    end = offset + limit
    return {
        "session_id": session_id,
        "cwd": session.cwd,
        "events": session.events[offset:end],
        "total_events": len(session.events),
        "next_offset": end if end < len(session.events) else None,
    }


@mcp.tool()
async def agy_create_session(
    ctx: Context, cwd: str, model: str | None = None, mode: str | None = None
) -> dict[str, Any]:
    """Create an empty AGY conversation. cwd must be an existing absolute directory on this
    Mac. Omitted model and mode use AGY defaults. Configuration includes available models and
    modes; use their IDs. Creation does not send a prompt or perform work.
    """
    directory = Path(cwd)
    if not directory.is_absolute() or not directory.is_dir():
        raise ValueError("cwd must be an existing absolute project directory")
    return await client(ctx).create(str(directory.resolve()), model, mode)


@mcp.tool()
async def agy_send_message(ctx: Context, session_id: str, message: str) -> dict[str, Any]:
    """Send a real task to a new or saved AGY conversation and return immediately. Poll
    agy_get_status for completion/output/errors. A second message while this bridge's prompt
    is running is rejected rather than spawning competing work. Uses existing AGY credentials.
    """
    if not message.strip():
        raise ValueError("message must not be empty")
    return await client(ctx).send(session_id, message)


@mcp.tool(annotations={"readOnlyHint": True})
async def agy_get_status(ctx: Context, session_id: str) -> dict[str, Any]:
    """Read execution status, latest assistant output and pending permission requests. completed
    means this bridge's latest prompt finished; inspect result.stopReason for its outcome.
    not_managed means no live execution state is known here, not that another terminal is idle.
    Use agy_read_session for history. Ordinary AGY terminals are not controlled by this endpoint.
    """
    bridge = client(ctx)
    session = bridge.sessions.get(session_id)
    if session is None:
        listing = await bridge.list_sessions()
        metadata = next((s for s in listing if s["sessionId"] == session_id), None)
        if metadata is None:
            raise ValueError(f"AGY session not found: {session_id}")
        return {"session_id": session_id, "status": "not_managed", "metadata": metadata}
    messages = [
        update.get("content", {}).get("text", "")
        for update in session.events[session.prompt_event_start :]
        if update.get("sessionUpdate") == "agent_message_chunk"
    ]
    return {
        "session_id": session_id,
        "status": session.status,
        "result": session.result,
        "error": session.error,
        "assistant_output": "".join(messages),
        "pending_permissions": [
            {"request_id": key, **request["params"]}
            for key, request in bridge.permissions.items()
            if request["params"].get("sessionId") == session_id
        ],
    }


@mcp.tool()
async def agy_respond_permission(ctx: Context, request_id: str, option_id: str) -> dict[str, Any]:
    """Answer a pending AGY permission request with one of its offered optionId values. Check
    the toolCall and option kind first; approve only within the user's existing authorization.
    This bridge never enables AGY's dangerously-skip-permissions flag.
    """
    return await client(ctx).answer_permission(request_id, option_id)


@mcp.tool()
async def agy_cancel(ctx: Context, session_id: str) -> dict[str, Any]:
    """Request cancellation of this bridge's active prompt. Cancellation is asynchronous;
    poll status until the request ends. Existing file changes are not rolled back.
    """
    return await client(ctx).cancel(session_id)


def create_app():
    app = mcp.streamable_http_app()
    mcp_lifespan = app.router.lifespan_context

    @asynccontextmanager
    async def process_lifespan(app):
        await bridge.start()
        try:
            async with mcp_lifespan(app) as state:
                yield state
        finally:
            await bridge.close()

    app.router.lifespan_context = process_lifespan
    return app


def main():
    uvicorn.run(create_app(), host="127.0.0.1", port=4327)
