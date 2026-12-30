import asyncio
import json
from dataclasses import dataclass, field


@dataclass
class Session:
    cwd: str
    configuration: dict = field(default_factory=dict)
    events: list[dict] = field(default_factory=list)
    status: str = "idle"
    result: dict | None = None
    error: str | None = None
    task: asyncio.Task | None = None
    prompt_event_start: int = 0


class AcpClient:
    def __init__(self, command: tuple[str, ...] = ("agy", "acp", "--disable-telemetry")):
        self.command = command
        self.process: asyncio.subprocess.Process | None = None
        self.reader_task: asyncio.Task | None = None
        self.pending: dict[int, asyncio.Future] = {}
        self.sessions: dict[str, Session] = {}
        self.permissions: dict[str, dict] = {}
        self.next_id = 0
        self.write_lock = asyncio.Lock()
        self.load_lock = asyncio.Lock()

    async def start(self):
        self.process = await asyncio.create_subprocess_exec(
            *self.command,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            limit=32 * 1024 * 1024,
        )
        self.reader_task = asyncio.create_task(self._read_messages())
        return await self.call(
            "initialize",
            {
                "protocolVersion": 1,
                "clientCapabilities": {},
                "clientInfo": {"name": "agy-sessions-mcp", "version": "0.1.0"},
            },
        )

    async def close(self):
        if self.process and self.process.returncode is None:
            self.process.terminate()
            try:
                await asyncio.wait_for(self.process.wait(), 5)
            except TimeoutError:
                self.process.kill()
                await self.process.wait()
        tasks = [s.task for s in self.sessions.values() if s.task and not s.task.done()]
        if self.reader_task:
            tasks.append(self.reader_task)
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)

    async def write(self, message: dict):
        if not self.process or self.process.returncode is not None:
            raise RuntimeError("AGY ACP is disconnected; restart agy-sessions-mcp")
        async with self.write_lock:
            self.process.stdin.write((json.dumps(message) + "\n").encode())
            await self.process.stdin.drain()

    async def call(self, method: str, params: dict, timeout: float | None = 60) -> dict:
        self.next_id += 1
        request_id = self.next_id
        future = asyncio.get_running_loop().create_future()
        self.pending[request_id] = future
        try:
            await self.write(
                {"jsonrpc": "2.0", "id": request_id, "method": method, "params": params}
            )
            return await asyncio.wait_for(future, timeout)
        except TimeoutError as error:
            raise RuntimeError(
                f"{method} timed out; its outcome is unknown, check status before retrying"
            ) from error
        finally:
            self.pending.pop(request_id, None)

    async def _read_messages(self):
        try:
            while line := await self.process.stdout.readline():
                message = json.loads(line)
                if "method" in message:
                    await self._handle_agent_message(message)
                elif (future := self.pending.get(message.get("id"))) and not future.done():
                    if "error" in message:
                        future.set_exception(RuntimeError(json.dumps(message["error"])))
                    else:
                        future.set_result(message.get("result", {}))
        except (ValueError, OSError) as error:
            self._fail_pending(f"AGY ACP stream failed: {error}")
        finally:
            self._fail_pending("AGY ACP disconnected; restart agy-sessions-mcp")

    def _fail_pending(self, message: str):
        for future in self.pending.values():
            if not future.done():
                future.set_exception(RuntimeError(message))

    async def _handle_agent_message(self, message: dict):
        params = message.get("params", {})
        session_id = params.get("sessionId")
        session = self.sessions.get(session_id)
        if message["method"] == "session/update" and session:
            update = params["update"]
            # Thought chunks are not conversation messages and make history noisy.
            if update.get("sessionUpdate") != "agent_thought_chunk":
                session.events.append(update)
        elif message["method"] == "session/request_permission" and "id" in message:
            self.permissions[str(message["id"])] = message
            if session:
                session.status = "waiting_for_permission"
        elif "id" in message:
            await self.write(
                {
                    "jsonrpc": "2.0",
                    "id": message["id"],
                    "error": {"code": -32601, "message": "Client capability not supported"},
                }
            )

    async def list_sessions(self, cwd: str | None = None, search: str | None = None) -> list[dict]:
        sessions, cursor = [], None
        while True:
            params = {"cursor": cursor} if cursor else {}
            if cwd:
                params["cwd"] = cwd
            result = await self.call("session/list", params)
            sessions.extend(result.get("sessions", []))
            cursor = result.get("nextCursor")
            if not cursor:
                break
        if cwd:
            sessions = [s for s in sessions if s.get("cwd") == cwd]
        if search:
            sessions = [s for s in sessions if search.casefold() in s.get("title", "").casefold()]
        return sorted(sessions, key=lambda s: s.get("updatedAt", ""), reverse=True)

    async def load(self, session_id: str) -> Session:
        async with self.load_lock:
            if session_id in self.sessions:
                return self.sessions[session_id]
            listing = await self.list_sessions()
            metadata = next((s for s in listing if s["sessionId"] == session_id), None)
            if metadata is None:
                raise ValueError(f"AGY session not found: {session_id}")
            session = Session(cwd=metadata["cwd"])
            self.sessions[session_id] = session
            try:
                session.configuration = await self.call(
                    "session/load",
                    {"sessionId": session_id, "cwd": session.cwd, "mcpServers": []},
                )
                session.prompt_event_start = len(session.events)
            except BaseException:
                self.sessions.pop(session_id, None)
                raise
            return session

    async def create(self, cwd: str, model: str | None, mode: str | None) -> dict:
        result = await self.call("session/new", {"cwd": cwd, "mcpServers": []})
        session_id = result["sessionId"]
        session = Session(cwd=cwd, configuration=result)
        self.sessions[session_id] = session
        # Return the created ID even if a requested setting is rejected, so the
        # caller can recover the conversation rather than create duplicates.
        try:
            if model:
                await self.call("session/set_model", {"sessionId": session_id, "modelId": model})
                session.configuration["models"]["currentModelId"] = model
            if mode:
                await self.call("session/set_mode", {"sessionId": session_id, "modeId": mode})
                session.configuration["modes"]["currentModeId"] = mode
        except (RuntimeError, OSError) as error:
            return {"session_id": session_id, "configuration_error": str(error)}
        return {"session_id": session_id, "configuration": session.configuration}

    async def send(self, session_id: str, message: str) -> dict:
        session = await self.load(session_id)
        if session.task and not session.task.done():
            raise ValueError("This AGY session is running; wait for completion or cancel it first")
        session.status, session.error, session.result = "running", None, None
        session.prompt_event_start = len(session.events)
        session.task = asyncio.create_task(self._prompt(session_id, message))
        return {"session_id": session_id, "status": "running"}

    async def _prompt(self, session_id: str, message: str):
        session = self.sessions[session_id]
        try:
            session.result = await self.call(
                "session/prompt",
                {"sessionId": session_id, "prompt": [{"type": "text", "text": message}]},
                timeout=None,
            )
            session.status = (
                "cancelled" if session.result.get("stopReason") == "cancelled" else "completed"
            )
        except (RuntimeError, OSError) as error:
            session.status, session.error = "failed", str(error)
        finally:
            self.permissions = {
                key: value
                for key, value in self.permissions.items()
                if value.get("params", {}).get("sessionId") != session_id
            }

    async def answer_permission(self, request_id: str, option_id: str) -> dict:
        request = self.permissions.get(request_id)
        if request is None:
            raise ValueError("Unknown or expired permission request")
        options = request["params"]["options"]
        if not any(option["optionId"] == option_id for option in options):
            raise ValueError("option_id must be one of the offered options")
        await self.write(
            {
                "jsonrpc": "2.0",
                "id": request["id"],
                "result": {"outcome": {"outcome": "selected", "optionId": option_id}},
            }
        )
        self.permissions.pop(request_id)
        session_id = request["params"]["sessionId"]
        session = self.sessions.get(session_id)
        if session:
            session.status = (
                "waiting_for_permission"
                if any(
                    r["params"].get("sessionId") == session_id for r in self.permissions.values()
                )
                else "running"
            )
        return {"request_id": request_id, "option_id": option_id}

    async def cancel(self, session_id: str) -> dict:
        session = self.sessions.get(session_id)
        if session is None or not session.task or session.task.done():
            raise ValueError("No MCP-managed request is running in this session")
        await self.write(
            {"jsonrpc": "2.0", "method": "session/cancel", "params": {"sessionId": session_id}}
        )
        session.status = "cancelling"
        return {"session_id": session_id, "status": "cancelling"}
