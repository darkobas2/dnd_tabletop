class_name DmAudio
extends Node

## The AI DM's ears and mouth on this computer: push-to-talk recording from the default microphone (AudioServer's input
## frames, read every frame: AudioStreamMicrophone recorded only silence on PipeWire) as 16 kHz mono WAV, and playback of
## speech (16-bit mono PCM) through an AudioStreamGenerator: whole lines (play_pcm) and streamed pieces (push_pcm, then
## flush) play one after another without gaps. A stream starts once PREBUFFER_S is waiting, or at flush().

signal speaking_changed(on: bool)

const RATE := 16000
const MAX_SECONDS := 60.0
const PREBUFFER_S := 0.25
const BUFFER_S := 0.5

## Bumped by stop_speaking(): a stream started before it must stop handing over audio.
var epoch := 0

var _recording := false
var _samples := PackedFloat32Array()   # mono, at the input's mix rate
var _started_ms := 0
var _out: AudioStreamPlayer
var _gen := AudioStreamGenerator.new()
var _playback: AudioStreamGeneratorPlayback
var _pending := PackedFloat32Array()   # speech not yet handed to the generator, from _read on
var _read := 0
var _rate := 0
var _playing := false
var _flushed := true                   # nothing more is on its way for now
var _capacity := 0                     # the generator's free frames when empty
var _odd := PackedByteArray()          # half a sample left over from the last piece


func _ready() -> void:
	_gen.buffer_length = BUFFER_S
	_out = AudioStreamPlayer.new()
	_out.stream = _gen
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
	if _playing:
		_fill()
		if _flushed and _queued() == 0 and _playback != null and _playback.get_frames_available() >= _capacity:
			_finish()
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


## Queues a whole line of 16-bit mono PCM at [param rate] Hz.
func play_pcm(pcm: PackedByteArray, rate: int) -> void:
	push_pcm(pcm, rate)
	flush()


## Adds a streamed piece of 16-bit mono PCM; it starts playing once a little is waiting.
func push_pcm(pcm: PackedByteArray, rate: int) -> void:
	if not _odd.is_empty():
		pcm = _odd + pcm
		_odd = PackedByteArray()
	if pcm.size() % 2 == 1:
		_odd = pcm.slice(pcm.size() - 1)
		pcm = pcm.slice(0, pcm.size() - 1)
	if pcm.is_empty() or rate <= 0:
		return
	if not _playing and _queued() == 0:
		_rate = rate
	if _read > 0:
		_pending = _pending.slice(_read)
		_read = 0
	_pending.append_array(pcm16_to_floats(pcm, rate, _rate))
	_flushed = false
	_start_if_ready()


## Nothing more is coming for now: what is waiting plays even when it is short, and playback ends after it.
func flush() -> void:
	_flushed = true
	_odd = PackedByteArray()
	_start_if_ready()


func stop_speaking() -> void:
	epoch += 1
	_pending = PackedFloat32Array()
	_read = 0
	_odd = PackedByteArray()
	_flushed = true
	_playing = false
	_playback = null
	_out.stop()
	speaking_changed.emit(false)


func is_speaking() -> bool:
	return _playing or _queued() > 0


func _queued() -> int:
	return _pending.size() - _read


func _start_if_ready() -> void:
	if _playing or _queued() == 0 or (not _flushed and _queued() < int(PREBUFFER_S * _rate)):
		return
	_gen.mix_rate = _rate
	_out.play()
	_playback = _out.get_stream_playback() as AudioStreamGeneratorPlayback
	_capacity = _playback.get_frames_available() if _playback != null else 0
	_playing = true
	_fill()
	speaking_changed.emit(true)


## Hands the generator as much waiting speech as it has room for.
func _fill() -> void:
	if _playback == null:
		return
	var n := mini(_playback.get_frames_available(), _queued())
	if n <= 0:
		return
	var frames := PackedVector2Array()
	frames.resize(n)
	for i in n:
		var v := _pending[_read + i]
		frames[i] = Vector2(v, v)
	_playback.push_buffer(frames)
	_read += n


func _finish() -> void:
	_playing = false
	_playback = null
	_out.stop()
	_pending = PackedFloat32Array()
	_read = 0
	speaking_changed.emit(false)


## 16-bit mono PCM at [param from_rate] Hz as float samples at [param to_rate] Hz (linear resampling).
static func pcm16_to_floats(pcm: PackedByteArray, from_rate: int, to_rate: int) -> PackedFloat32Array:
	var n := pcm.size() >> 1
	var out := PackedFloat32Array()
	if n == 0:
		return out
	if from_rate == to_rate or from_rate <= 0 or to_rate <= 0:
		out.resize(n)
		for i in n:
			out[i] = pcm.decode_s16(i * 2) / 32768.0
		return out
	var step := float(from_rate) / to_rate
	var m := int(n / step)
	out.resize(m)
	for i in m:
		var at := i * step
		var a := int(at)
		var b := mini(a + 1, n - 1)
		var t := at - a
		out[i] = (pcm.decode_s16(a * 2) * (1.0 - t) + pcm.decode_s16(b * 2) * t) / 32768.0
	return out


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
