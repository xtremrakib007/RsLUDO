class_name WebVoiceDevice
extends VoiceDevice
## Voice in the browser, with the browser's own sound (Web Audio). In the web version the
## engine mixes sound on the same thread that draws the board, so every slow frame made a
## hole in the voices. The browser records and plays on a thread of its own.

const _PAGE := """(function () {
	if (window.rsVoice) { return; }
	var Ctx = window.AudioContext || window.webkitAudioContext;
	var RATE = 16000, LEAD = 0.03, TAIL = 0.08;
	var out = null, mixer = null, voices = {};
	var turn = 0, state = 'idle', rec = null, parts = [], kept = 0;

	function context(rate) {
		try { return new Ctx({ sampleRate: rate, latencyHint: 'interactive' }); } catch (e) { return new Ctx(); }
	}
	// Browsers start sound only after a tap, and phones stop it during a call.
	function wake() {
		[out, rec && rec.ctx].forEach(function (c) { if (c && c.state !== 'running' && c.state !== 'closed') { c.resume().catch(function () {}); } });
	}
	['pointerdown', 'pointerup', 'touchend', 'keydown'].forEach(function (n) { window.addEventListener(n, wake, true); });
	document.addEventListener('visibilitychange', function () { if (!document.hidden) { wake(); } });

	function toText(floats) {
		var b = new Uint8Array(floats.buffer, floats.byteOffset, floats.byteLength), s = '';
		for (var i = 0; i < b.length; i += 8192) { s += String.fromCharCode.apply(null, b.subarray(i, i + 8192)); }
		return btoa(s);
	}
	function toFloats(text) {
		var s = atob(text), b = new Uint8Array(s.length);
		for (var i = 0; i < s.length; i++) { b[i] = s.charCodeAt(i); }
		return new Float32Array(b.buffer);
	}

	// --- microphone ---
	function keep(part) {
		parts.push(part);
		kept += part.length;
		// Older than this is no longer live.
		while (kept > RATE * 0.6) { kept -= parts.shift().length; }
	}
	function record(stream) {
		var ctx = context(RATE), source;
		try { source = ctx.createMediaStreamSource(stream); } catch (e) {
			// Some browsers record only at the device's own rate.
			ctx.close();
			ctx = new Ctx();
			source = ctx.createMediaStreamSource(stream);
		}
		var r = rec = { ctx: ctx, stream: stream, node: null };
		var last = source, step = ctx.sampleRate / RATE, at = 0, held = 0;
		var lows = step > 1.01 ? [0.5412, 1.3066] : [];
		lows.forEach(function (q) {
			var f = ctx.createBiquadFilter();
			f.type = 'lowpass'; f.frequency.value = 7000; f.Q.value = 20 * Math.log10(q);
			last.connect(f);
			last = f;
		});
		var rumble = ctx.createBiquadFilter();
		rumble.type = 'highpass'; rumble.frequency.value = 90;
		last.connect(rumble);
		last = rumble;
		function take(input) {
			if (rec !== r) { return; }
			if (Math.abs(step - 1) < 0.0001) { keep(input); return; }
			var made = [];
			for (; at < input.length; at += step) {
				var i = Math.floor(at), before = i > 0 ? input[i - 1] : held;
				made.push(before + (input[i] - before) * (at - i));
			}
			at -= input.length;
			held = input[input.length - 1];
			keep(new Float32Array(made));
		}
		function attach(node) {
			if (rec !== r) { return; }
			r.node = node;
			last.connect(node);
			// Unconnected nodes are not run everywhere. It gives out silence.
			node.connect(ctx.destination);
		}
		function simple() {
			var node = ctx.createScriptProcessor(1024, 1, 1);
			node.onaudioprocess = function (e) { take(new Float32Array(e.inputBuffer.getChannelData(0))); };
			attach(node);
		}
		if (ctx.audioWorklet) {
			var code = 'class P extends AudioWorkletProcessor{constructor(){super();this.b=new Float32Array(320);this.n=0}' +
				'process(i){var c=i[0][0];if(c)for(var k=0;k<c.length;k++){this.b[this.n++]=c[k];if(this.n===320){this.port.postMessage(this.b);this.b=new Float32Array(320);this.n=0}}return true}}' +
				'registerProcessor("rs-voice",P)';
			var url = URL.createObjectURL(new Blob([code], { type: 'text/javascript' }));
			ctx.audioWorklet.addModule(url).then(function () {
				var node = new AudioWorkletNode(ctx, 'rs-voice', { channelCount: 1, channelCountMode: 'explicit' });
				node.port.onmessage = function (e) { take(e.data); };
				attach(node);
			}).catch(simple).then(function () { URL.revokeObjectURL(url); });
		} else { simple(); }
	}
	function session(type) { try { if (navigator.audioSession) { navigator.audioSession.type = type; } } catch (e) {} }
	function stopMic() {
		turn++;
		state = 'idle';
		parts = []; kept = 0;
		if (!rec) { return; }
		var old = rec;
		rec = null;
		old.stream.getTracks().forEach(function (t) { t.onended = null; t.stop(); });
		old.ctx.close();
		session('auto');
	}
	function startMic() {
		stopMic();
		var mine = turn, md = navigator.mediaDevices;
		if (!Ctx || !md || !md.getUserMedia) { state = 'unsupported'; return; }
		state = 'asking';
		session('play-and-record');
		md.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true, channelCount: 1 } }).then(function (stream) {
			if (mine !== turn) { stream.getTracks().forEach(function (t) { t.stop(); }); return; }
			record(stream);
			state = 'on';
			// A headset taken out, or another app took the microphone.
			stream.getTracks().forEach(function (t) { t.onended = function () { if (mine === turn) { startMic(); } }; });
			wake();
		}).catch(function (e) { if (mine === turn) { session('auto'); state = (e && e.name) || 'Error'; } });
	}
	function read() {
		if (!kept) { return ''; }
		var all = new Float32Array(kept), n = 0;
		parts.forEach(function (p) { all.set(p, n); n += p.length; });
		parts = []; kept = 0;
		return toText(all);
	}

	// --- voices ---
	function speakers() {
		if (out) { return; }
		// At the voices' own rate, so pieces join without a seam.
		out = context(RATE);
		// Several talking at once do not crackle.
		mixer = out.createDynamicsCompressor();
		mixer.threshold.value = -6; mixer.knee.value = 6; mixer.ratio.value = 12; mixer.attack.value = 0.003; mixer.release.value = 0.15;
		mixer.connect(out.destination);
		wake();
	}
	function sound(voice, samples, when, fade) {
		var buffer = out.createBuffer(1, samples.length, RATE), source = out.createBufferSource(), gain = out.createGain();
		buffer.getChannelData(0).set(samples);
		source.buffer = buffer;
		if (fade) {
			gain.gain.setValueAtTime(1, when);
			gain.gain.linearRampToValueAtTime(0, when + samples.length / RATE);
		}
		source.connect(gain);
		gain.connect(voice.gain);
		source.onended = function () { gain.disconnect(); };
		source.start(when);
		return { source: source, gain: gain };
	}
	// The last sound going on: what is heard if the next piece comes late.
	function tail(samples) {
		var end = samples.length, best = 80, score = -Infinity, i;
		if (end < 480) { return null; }
		for (var shift = 80; shift <= 240; shift++) {
			var same = 0, energy = 0.0001;
			for (i = end - 240; i < end; i += 2) { same += samples[i] * samples[i - shift]; energy += samples[i - shift] * samples[i - shift]; }
			if (same / Math.sqrt(energy) > score) { score = same / Math.sqrt(energy); best = shift; }
		}
		var made = new Float32Array(Math.round(TAIL * RATE));
		for (i = 0; i < made.length; i++) { made[i] = samples[end - best + i % best]; }
		return made;
	}
	function play(id, text) {
		speakers();
		// Not allowed to sound yet: waiting voices would all come at once later.
		if (out.state !== 'running') { wake(); return; }
		var samples = toFloats(text), now = out.currentTime;
		var v = voices[id];
		if (!v) { v = voices[id] = { gain: out.createGain(), end: 0, tail: null, playing: [] }; v.gain.connect(mixer); }
		v.playing = v.playing.filter(function (p) { return p.end > now; });
		if (v.end > now + 0.003) {
			if (v.tail) { v.tail.source.stop(v.end); }
		} else {
			v.end = Math.ceil((now + LEAD) * RATE) / RATE;
			if (v.tail) {
				v.tail.gain.gain.cancelScheduledValues(now);
				v.tail.gain.gain.setTargetAtTime(0, now, 0.006);
			}
		}
		var made = sound(v, samples, v.end, false);
		v.end += samples.length / RATE;
		v.playing.push({ source: made.source, end: v.end });
		var more = tail(samples);
		v.tail = more ? sound(v, more, v.end, true) : null;
	}
	function waiting(id) {
		var v = voices[id];
		return v && out.state === 'running' ? Math.max(0, (v.end - out.currentTime) * 1000) : 0;
	}
	function stop(id) {
		var v = voices[id];
		if (!v) { return; }
		delete voices[id];
		v.gain.gain.setTargetAtTime(0, out.currentTime, 0.005);
		setTimeout(function () {
			v.playing.forEach(function (p) { try { p.source.stop(); } catch (e) {} });
			if (v.tail) { try { v.tail.source.stop(); } catch (e) {} }
			v.gain.disconnect();
		}, 60);
	}

	window.rsVoice = { startMic: startMic, stopMic: stopMic, micState: function () { return state; }, read: read, play: play, waiting: waiting, stop: stop };
	if (Ctx) { speakers(); }
})();"""

var _page: JavaScriptObject


## Null in a browser without Web Audio.
static func connect_page() -> WebVoiceDevice:
	JavaScriptBridge.eval(_PAGE, true)
	if not bool(JavaScriptBridge.eval("!!(window.AudioContext || window.webkitAudioContext)", true)):
		return null
	var made := WebVoiceDevice.new()
	made._page = JavaScriptBridge.get_interface("rsVoice")
	return made if made._page != null else null


func start_mic() -> void: _page.startMic()
func stop_mic() -> void: _page.stopMic()
func mic_state() -> String: return str(_page.micState())
func skip_recorded() -> void: _page.read()
func play(id: String, samples: PackedFloat32Array) -> void: _page.play(id, Marshalls.raw_to_base64(samples.to_byte_array()))
func waiting_ms(id: String) -> float: return float(_page.waiting(id))
func stop(id: String) -> void: _page.stop(id)


func read() -> PackedFloat32Array:
	var text := str(_page.read())
	return PackedFloat32Array() if text.is_empty() else Marshalls.base64_to_raw(text).to_float32_array()
