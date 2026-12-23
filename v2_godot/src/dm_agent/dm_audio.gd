class_name DmAudio
extends Node

## The AI DM's ears and mouth on this computer: push-to-talk recording from the default microphone (a muted bus with an
## AudioEffectRecord) as 16 kHz mono WAV, and playback of speech (16-bit PCM) one line after another.

signal speaking_changed(on: bool)

const BUS := "DmMic"
const RATE := 16000
const MAX_SECONDS := 60.0

var _record: AudioEffectRecord
var _mic: AudioStreamPlayer
var _out: AudioStreamPlayer
var _queue: Array[AudioStreamWAV] = []
var _started_ms := 0


func _ready() -> void:
	_out = AudioStreamPlayer.new()
	_out.finished.connect(_next)
	add_child(_out)


## Why recording cannot work here ("" = it can).
static func mic_problem() -> String:
	if not ProjectSettings.get_setting("audio/driver/enable_input", false):
		return "Microphone input is off in the project settings."
	if AudioServer.get_input_device_list().is_empty():
		return "No microphone found."
	return ""


func is_recording() -> bool:
	return _record != null and _record.is_recording_active()


func start_recording() -> String:
	var why := mic_problem()
	if why != "":
		return why
	_ensure_bus()
	_mic.play()
	_record.set_recording_active(true)
	_started_ms = Time.get_ticks_msec()
	return ""


## The recording as WAV bytes (16 kHz mono); empty when nothing was recorded.
func stop_recording() -> PackedByteArray:
	if not is_recording():
		return PackedByteArray()
	_record.set_recording_active(false)
	_mic.stop()
	var wav := _record.get_recording()
	if wav == null or wav.data.is_empty():
		return PackedByteArray()
	return to_wav(wav.data, wav.mix_rate, wav.stereo)


func recording_seconds() -> float:
	return (Time.get_ticks_msec() - _started_ms) / 1000.0 if is_recording() else 0.0


func _process(_delta: float) -> void:
	if is_recording() and recording_seconds() > MAX_SECONDS:
		_record.set_recording_active(false)


## Queues 16-bit mono PCM at [param rate] Hz.
func play_pcm(pcm: PackedByteArray, rate: int) -> void:
	if pcm.is_empty():
		return
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	w.data = pcm
	_queue.append(w)
	if not _out.playing:
		_next()


func stop_speaking() -> void:
	_queue.clear()
	_out.stop()
	_out.stream = null
	speaking_changed.emit(false)


func is_speaking() -> bool:
	return _out.playing or not _queue.is_empty()


func _next() -> void:
	if _queue.is_empty():
		_out.stream = null
		speaking_changed.emit(false)
		return
	_out.stream = _queue.pop_front()
	_out.play()
	speaking_changed.emit(true)


func _ensure_bus() -> void:
	if _record != null:
		return
	var i := AudioServer.get_bus_index(BUS)
	if i < 0:
		AudioServer.add_bus()
		i = AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, BUS)
		AudioServer.set_bus_mute(i, true)
		AudioServer.add_bus_effect(i, AudioEffectRecord.new())
	_record = AudioServer.get_bus_effect(i, 0) as AudioEffectRecord
	_record.format = AudioStreamWAV.FORMAT_16_BITS
	_mic = AudioStreamPlayer.new()
	_mic.stream = AudioStreamMicrophone.new()
	_mic.bus = BUS
	add_child(_mic)


## 16-bit PCM ([param stereo] interleaved, [param rate] Hz) as a 16 kHz mono WAV file.
static func to_wav(pcm16: PackedByteArray, rate: int, stereo: bool) -> PackedByteArray:
	var ch := 2 if stereo else 1
	var frames := pcm16.size() / (2 * ch)
	var step := float(rate) / RATE
	var n := int(frames / step)
	var out := PackedByteArray()
	out.resize(44 + n * 2)
	for i in n:
		var a := int(i * step)
		var b := mini(frames, int((i + 1) * step))
		var sum := 0
		var count := 0
		for f in range(a, maxi(a + 1, b)):
			for c in ch:
				sum += pcm16.decode_s16((f * ch + c) * 2)
				count += 1
		out.encode_s16(44 + i * 2, clampi(sum / maxi(1, count), -32768, 32767))
	_header(out, n * 2)
	return out


static func _header(buf: PackedByteArray, data_len: int) -> void:
	buf.encode_u32(0, 0x46464952)       # "RIFF"
	buf.encode_u32(4, 36 + data_len)
	buf.encode_u32(8, 0x45564157)       # "WAVE"
	buf.encode_u32(12, 0x20746d66)      # "fmt "
	buf.encode_u32(16, 16)
	buf.encode_u16(20, 1)
	buf.encode_u16(22, 1)
	buf.encode_u32(24, RATE)
	buf.encode_u32(28, RATE * 2)
	buf.encode_u16(32, 2)
	buf.encode_u16(34, 16)
	buf.encode_u32(36, 0x61746164)      # "data"
	buf.encode_u32(40, data_len)
