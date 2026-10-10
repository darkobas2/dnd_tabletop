"""WebSocket client checks against the player-view server (python websockets, which offers
permessage-deflate and validates the RFC 6455 handshake). Prints one JSON object.
Usage: ws_probe.py <port> [path]   -- the server must echo text messages back as-is."""
import asyncio, json, sys, time
import websockets

port = int(sys.argv[1])
path = sys.argv[2] if len(sys.argv) > 2 else "/ws"
res = {}

async def main():
    url = f"ws://127.0.0.1:{port}{path}"
    async with websockets.connect(url, max_size=None, open_timeout=5) as ws:
        res["handshake"] = "ok"
        res["extensions"] = [str(e) for e in ws.protocol.extensions]   # [] = deflate declined
        res["hello"] = await asyncio.wait_for(ws.recv(), 5)
        await ws.send(json.dumps({"type": "echo", "n": 1}))
        res["echo"] = await asyncio.wait_for(ws.recv(), 5)
        big = "x" * 40000                                     # 16-bit length + big unmask
        await ws.send(big)
        res["big_ok"] = (await asyncio.wait_for(ws.recv(), 5)) == big
        await ws.send(["frag", "mented ", "message"])         # fragmented text message
        res["fragmented"] = await asyncio.wait_for(ws.recv(), 5)
        t = time.perf_counter()
        pong = await ws.ping(b"hi")
        await asyncio.wait_for(pong, 5)
        res["ping_ms"] = round(1000 * (time.perf_counter() - t), 1)
        await ws.send("ünïcødé ✓ 🧙")
        res["unicode"] = await asyncio.wait_for(ws.recv(), 5)
        try:
            await ws.send("y" * 70000)                          # over the server's message limit
            res["oversize"] = await asyncio.wait_for(ws.recv(), 5)
        except websockets.exceptions.ConnectionClosed as e:
            res["oversize_close_code"] = e.rcvd.code if e.rcvd else None
    # a clean close initiated by the client
    async with websockets.connect(url, open_timeout=5) as ws2:
        await asyncio.wait_for(ws2.recv(), 5)
        await ws2.close(code=1000, reason="bye")
        res["close_code"] = ws2.close_code
        res["close_reason"] = ws2.close_reason

try:
    asyncio.run(main())
except Exception as e:  # noqa
    res["error"] = f"{type(e).__name__}: {e}"
print(json.dumps(res))
