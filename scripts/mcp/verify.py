"""验证两种 MCP 发现流程。只检查协议，不查询用户文件。"""
import json
import subprocess
import sys
from pathlib import Path

binary = Path(sys.argv[1]).absolute()
reads = {"index_status", "get_search_settings", "search_files", "ocr_image"}
writes = {f"{action}_index_folder" for action in ("add", "remove", "exclude", "unexclude", "pause", "resume", "relink", "refresh", "rebuild")}
confirm = {"remove_index_folder", "rebuild_index_folder", "relink_index_folder"}
client = {"name": "popdo-test", "version": "1"}
meta = {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientInfo": client, "io.modelcontextprotocol/clientCapabilities": {}}


def check(modern):
    discovery = [("server/discover", {})] if modern else [
        ("initialize", {"protocolVersion": "2025-11-25", "clientInfo": client, "capabilities": {}}),
        ("notifications/initialized", None)]
    messages = []
    for method, params in discovery + [
        ("tools/list", {}), ("ping", {}),
        ("tools/call", {"name": "search_files", "arguments": {"query": "x", "limit": -1}}),
        ("tools/call", {"name": "search_files", "arguments": {"query": "x", "limit": True}}),
        ("tools/call", {"name": "search_files", "arguments": {"query": "  "}}),
        ("tools/call", {"name": "search_files", "arguments": {"query": "x\u2028y\u0085z", "limit": 0}}),
        ("tools/call", {"name": "index_status", "arguments": {"unexpected": True}}),
        ("tools/call", {"name": "not_a_tool", "arguments": {}}),
        ("tools/call", {"name": "remove_index_folder", "arguments": {"path": "invalid"}}),
        ("tools/call", {"name": "remove_index_folder", "arguments": {"path": "invalid", "confirm": 1}}),
        ("tools/call", {"name": "rebuild_index_folder", "arguments": {"path": "invalid", "confirm": False}}),
        ("tools/call", {"name": "relink_index_folder", "arguments": {"path": "invalid", "confirm": True}}),
        ("tools/call", {"name": "pause_index_folder", "arguments": {"path": " "}}),
        ("missing", {}),
    ]:
        request = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            if modern:
                params["_meta"] = meta
            request.update(id=str(len(messages)), params=params)
        messages.append(json.dumps(request, ensure_ascii=False))
    result = subprocess.run([binary], input="\n".join(messages) + "\n", encoding="utf-8", stdout=subprocess.PIPE, cwd="/", timeout=12, check=True)
    responses = [json.loads(line) for line in result.stdout.strip().split("\n")]
    assert len(responses) == len(messages) - (0 if modern else 1)
    assert all(r["jsonrpc"] == "2.0" for r in responses)
    assert [r["id"] for r in responses] == [str(i) for i in range(len(messages)) if modern or i != 1]
    first, listing = [r["result"] for r in responses[:2]]
    if modern:
        assert "2026-07-28" in first["supportedVersions"]
        for obj in first, listing:
            assert obj["resultType"] == "complete" and obj["ttlMs"] >= 0 and obj["cacheScope"] == "private"
            assert obj["_meta"]["io.modelcontextprotocol/serverInfo"]["name"] == "popdo"
    else:
        assert first["protocolVersion"] == "2025-11-25" and first["serverInfo"]["name"] == "popdo"
    assert {t["name"] for t in listing["tools"]} == reads | writes
    for tool in listing["tools"]:
        name, hints, schema = tool["name"], tool["annotations"], tool["inputSchema"]
        assert hints["readOnlyHint"] == (name in reads) and not schema["additionalProperties"]
        assert hints["destructiveHint"] == (name in confirm)
        assert ("confirm" in schema["required"]) == (name in confirm)
    assert "result" in responses[2]
    assert [r["error"]["code"] for r in responses[3:]] == [-32602] * (len(responses) - 4) + [-32601]


check(True)
check(False)
print("MCP discovery and argument checks passed for 2026-07-28 and 2025-11-25.")
