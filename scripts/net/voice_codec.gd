class_name VoiceCodec
extends RefCounted
## Small, dependency-free voice compression for online voice chat: microphone
## audio is turned into 16 kHz mono and packed with IMA ADPCM (4 bits a sample,
## about 64 kbit/s before the base64 the server needs). Speech stays clear and
## a quarter second of talking fits in one small message.

const RATE := 16000
## Header: predictor (int16, little endian), step index (byte), reserved (byte).
const HEADER := 4

const _INDEX_TABLE := [-1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8]
const _STEP_TABLE := [
	7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
	50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230,
	253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
	1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327,
	3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487,
	12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
]


## Packs one stream of sound piece by piece. Every piece starts where the last one
## ended; starting each from nothing would make a click at every join.
class Encoder:
	extends RefCounted
	var predictor := 0
	var index := 0
	var fresh := true

	func encode(samples: PackedFloat32Array) -> PackedByteArray:
		return VoiceCodec.encode(samples, self)


## Samples in -1..1 -> ADPCM bytes. An odd sample count is padded with silence.
static func encode(samples: PackedFloat32Array, stream: Encoder = null) -> PackedByteArray:
	var out := PackedByteArray()
	var count := samples.size()
	out.resize(HEADER + (count + 1) / 2)
	var predictor := clampi(int(samples[0] * 32767.0), -32768, 32767) if count > 0 else 0
	var index := 0
	if stream != null and not stream.fresh:
		predictor = stream.predictor
		index = stream.index
	out.encode_s16(0, predictor)
	out[2] = index
	out[3] = 0
	var byte := 0
	for i in count:
		var sample := clampi(int(samples[i] * 32767.0), -32768, 32767)
		var step: int = _STEP_TABLE[index]
		var diff := sample - predictor
		var code := 0
		if diff < 0:
			code = 8
			diff = -diff
		var delta := step >> 3
		if diff >= step:
			code |= 4
			diff -= step
			delta += step
		if diff >= step >> 1:
			code |= 2
			diff -= step >> 1
			delta += step >> 1
		if diff >= step >> 2:
			code |= 1
			delta += step >> 2
		predictor = clampi(predictor - delta if code & 8 else predictor + delta, -32768, 32767)
		index = clampi(index + _INDEX_TABLE[code], 0, 88)
		if i % 2 == 0:
			byte = code
		else:
			out[HEADER + i / 2] = byte | (code << 4)
	if count % 2 == 1:
		out[HEADER + count / 2] = byte
	if stream != null:
		stream.predictor = predictor
		stream.index = index
		stream.fresh = false
	return out


## ADPCM bytes -> samples in -1..1 (always an even count).
static func decode(data: PackedByteArray) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if data.size() < HEADER:
		return out
	var predictor := data.decode_s16(0)
	var index := clampi(data[2], 0, 88)
	out.resize((data.size() - HEADER) * 2)
	var n := 0
	for b in range(HEADER, data.size()):
		var value := data[b]
		for code in [value & 0x0f, value >> 4]:
			var step: int = _STEP_TABLE[index]
			var delta := step >> 3
			if code & 4:
				delta += step
			if code & 2:
				delta += step >> 1
			if code & 1:
				delta += step >> 2
			predictor = clampi(predictor - delta if code & 8 else predictor + delta, -32768, 32767)
			index = clampi(index + _INDEX_TABLE[code], 0, 88)
			out[n] = predictor / 32768.0
			n += 1
	return out


## Loudness of a block (root mean square, 0..1).
static func rms(samples: PackedFloat32Array) -> float:
	if samples.is_empty():
		return 0.0
	var total := 0.0
	for v in samples:
		total += v * v
	return sqrt(total / samples.size())


## Turns stereo audio at any rate into 16 kHz mono, keeping its place between
## calls so a stream can be fed in pieces of any size.
class Downsampler:
	extends RefCounted
	var ratio: float
	var _buffer := PackedFloat32Array()
	var _pos := 0.0

	func _init(input_rate: float, output_rate: float = 16000.0) -> void:
		ratio = maxf(1.0, input_rate / output_rate)

	func push(frames: PackedVector2Array) -> PackedFloat32Array:
		var start_size := _buffer.size()
		_buffer.resize(start_size + frames.size())
		for i in frames.size():
			_buffer[start_size + i] = (frames[i].x + frames[i].y) * 0.5
		var out := PackedFloat32Array()
		# Each output sample averages exactly the stretch of input it covers, parts of
		# samples included: whole samples only would add noise at 44.1 kHz.
		var size := _buffer.size()
		var sums := PackedFloat64Array()
		sums.resize(size + 1)
		var total := 0.0
		for i in size:
			total += _buffer[i]
			sums[i + 1] = total
		var before := _sum_at(sums, _pos)
		while _pos + ratio <= size:
			_pos += ratio
			var after := _sum_at(sums, _pos)
			out.append((after - before) / ratio)
			before = after
		var used := int(_pos)
		if used > 0:
			_buffer = _buffer.slice(used)
			_pos -= used
		return out

	## The sum of the input up to `at`, which may lie between two samples.
	func _sum_at(sums: PackedFloat64Array, at: float) -> float:
		var i := int(at)
		if i + 1 >= sums.size():
			return sums[sums.size() - 1]
		return sums[i] + (sums[i + 1] - sums[i]) * (at - i)
