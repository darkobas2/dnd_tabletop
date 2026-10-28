class_name TunnelPeer
extends RefCounted

## One phone connection that arrives through the site's room (SiteTunnel) instead of a TCP socket: PlayerHttpServer
## reads and writes it like a StreamPeerTCP. [member inbox] holds the phone's bytes, [member outbox] the answer still
## to go to the site; at most [member window] bytes are on their way unacknowledged.

const WINDOW := 4 * 1024 * 1024

var id := 0
var inbox := PackedByteArray()
var outbox := PackedByteArray()
## Bytes sent to the site that it has not acknowledged yet.
var unacked := 0
var window := WINDOW
## The phone went away (the site said so).
var remote_closed := false
## The server is done with it; the tunnel tells the site once the outbox is empty.
var local_closed := false


func is_open() -> bool:
	return not remote_closed and not local_closed


func read_all() -> PackedByteArray:
	var b := inbox
	inbox = PackedByteArray()
	return b


## Takes what fits in the window: the number of bytes taken.
func write(data: PackedByteArray) -> int:
	if not is_open():
		return -1
	var room := window - unacked - outbox.size()
	if room <= 0:
		return 0
	var n := mini(room, data.size())
	outbox.append_array(data if n == data.size() else data.slice(0, n))
	return n


func close() -> void:
	local_closed = true
