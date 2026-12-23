class_name DmAudio
extends Node

## The AI DM's ears and mouth on this computer: push-to-talk recording from the default microphone (AudioServer's input
## frames, read every frame: AudioStreamMicrophone recorded only silence on PipeWire) as 16 kHz mono WAV, and playback of
## speech (16-bit PCM) one line after another.

signal speaking_changed(on: bool)

const RATE := 16000
const MAX_SECONDS := 60.0

var _recording := false
var _samples := PackedFloat32Array()   # mono, at the input's mix rate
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
	return _recording


func start_recording() -> String:
	var why := mic_problem()
	if why != "":
		return why
	if AudioServer.set_input_device_active(true) != OK:
		return "The microphone could not be opened."
	_drain(false)
	_samples = PackedFloat32Array()
	_recording = true
	_started_ms = Time.get_ticks_msec()
	return ""


## The recording as WAV bytes (16 kHz mono); empty when nothing was recorded.
func stop_recording() -> PackedByteArray:
	if not _recording:
		return PackedByteArray()
	_drain(true)
	_recording = false
	AudioServer.set_input_device_active(false)
	return floats_to_wav(_samples, int(AudioServer.get_input_mix_rate()))


func recording_seconds() -> float:
	return (Time.get_ticks_msec() - _started_ms) / 1000.0 if _recording else 0.0


## The loudest sample so far (0..1), to show that the microphone hears something.
func level() -> float:
	var peak := 0.0
	for i in range(maxi(0, _samples.size() - 4000), _samples.size()):
		peak = maxf(peak, absf(_samples[i]))
	return peak


func _process(_delta: float) -> void:
	if not _recording:
		return
	_drain(true)
	if recording_seconds() > MAX_SECONDS:
		_drain(true)
		AudioServer.set_input_device_active(false)
		_recording = false


## Reads the input frames waiting (keeping them as mono when [param keep]).
func _drain(keep: bool) -> void:
	var n := AudioServer.get_input_frames_available()
	if n <= 0:
		return
	var frames := AudioServer.get_input_frames(n)
	if not keep:
		return
	var at := _samples.size()
	_samples.resize(at + frames.size())
	for i in frames.size():
		_samples[at + i] = (frames[i].x + frames[i].y) * 0.5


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


## The loudest sample of a WAV file from to_wav() (0..32767).
static func wav_peak(wav: PackedByteArray) -> int:
	var peak := 0
	for i in range(44, wav.size() - 1, 2):
		peak = maxi(peak, absi(wav.decode_s16(i)))
	return peak


## Mono float samples at [param rate] Hz as a 16 kHz mono WAV file.
static func floats_to_wav(samples: PackedFloat32Array, rate: int) -> PackedByteArray:
	var pcm := PackedByteArray()
	pcm.resize(samples.size() * 2)
	for i in samples.size():
		pcm.encode_s16(i * 2, clampi(int(samples[i] * 32767.0), -32768, 32767))
	return to_wav(pcm, maxi(1, rate), false)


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
