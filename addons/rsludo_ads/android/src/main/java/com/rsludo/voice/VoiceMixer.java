package com.rsludo.voice;

import java.util.HashMap;
import java.util.Map;

/**
 * Puts the voices of several players together, a small block at a time. Voices wait here
 * until they are played. One that runs out in the middle of a word is drawn out and faded
 * instead of leaving a hole. Nothing from Android is used, so it can be tried anywhere.
 */
final class VoiceMixer {
	static final int RATE = 16000;
	/** How long the last sound goes on when nothing new comes. */
	private static final int TAIL = RATE * 80 / 1000;
	/** The step from a drawn out sound (or nothing) to the next piece is spread over this. */
	private static final int BLEND = 64;
	/** More than this waiting is never useful (the game itself stays far below). */
	private static final int MOST = RATE * 2;

	private static final class Voice {
		final float[] queue = new float[MOST];
		int from;
		int waiting;
		/** The last sound played, to go on from: one wave of a voice fits twice. */
		final float[] recent = new float[480];
		int recentAt;
		int repeat;
		final float[] tail = new float[240];
		int tailAt = TAIL;
		float last;
		float jump;
		int blendAt = BLEND;
		boolean dry = true;
	}

	private final Map<String, Voice> voices = new HashMap<>();
	private float gain = 1f;

	synchronized void add(String id, float[] samples) {
		Voice v = voices.get(id);
		if (v == null) {
			v = new Voice();
			voices.put(id, v);
		}
		for (int i = 0; i < samples.length && v.waiting < MOST; i++) {
			v.queue[(v.from + v.waiting) % MOST] = samples[i];
			v.waiting++;
		}
	}

	synchronized double waitingMs(String id) {
		Voice v = voices.get(id);
		return v == null ? 0 : v.waiting * 1000.0 / RATE;
	}

	synchronized void remove(String id) {
		voices.remove(id);
	}

	synchronized void clear() {
		voices.clear();
	}

	/** Fills `out` with the next moment of sound. False when nobody was heard in it. */
	synchronized boolean mix(short[] out) {
		float[] sum = new float[out.length];
		boolean heard = false;
		for (Voice v : voices.values()) {
			if (v.waiting == 0 && v.dry && v.tailAt >= TAIL) {
				continue;
			}
			heard = true;
			for (int i = 0; i < out.length; i++) {
				sum[i] += next(v);
			}
		}
		float peak = 0f;
		for (float s : sum) {
			peak = Math.max(peak, Math.abs(s));
		}
		// Several talking at once do not crackle: loud moments are turned down, then slowly up.
		float wanted = peak * gain > 0.95f ? 0.95f / peak : Math.min(1f, gain * 1.02f);
		float start = Math.min(gain, peak > 0f ? 0.999f / peak : 1f);
		if (wanted * peak > 0.95f) {
			wanted = 0.95f / peak;
		}
		for (int i = 0; i < out.length; i++) {
			float g = start + (wanted - start) * i / out.length;
			out[i] = (short) (Math.max(-1f, Math.min(1f, sum[i] * g)) * 32767f);
		}
		gain = wanted;
		return heard;
	}

	private static float next(Voice v) {
		float value;
		if (v.waiting > 0) {
			value = v.queue[v.from];
			v.from = (v.from + 1) % MOST;
			v.waiting--;
			if (v.dry) {
				v.dry = false;
				v.jump = v.last - value;
				v.blendAt = 0;
			}
			if (v.blendAt < BLEND) {
				value += v.jump * (1f - (float) v.blendAt++ / BLEND);
			}
			v.recent[v.recentAt] = value;
			v.recentAt = (v.recentAt + 1) % v.recent.length;
		} else {
			if (!v.dry) {
				v.dry = true;
				v.tailAt = 0;
				float[] sound = new float[v.recent.length];
				for (int i = 0; i < sound.length; i++) {
					sound[i] = v.recent[(v.recentAt + i) % sound.length];
				}
				v.repeat = repeatLength(sound);
				System.arraycopy(sound, sound.length - v.repeat, v.tail, 0, v.repeat);
			}
			if (v.tailAt >= TAIL) {
				v.last = 0f;
				return 0f;
			}
			value = v.tail[v.tailAt % v.repeat] * (1f - (float) v.tailAt / TAIL);
			v.tailAt++;
		}
		v.last = value;
		return value;
	}

	/** The shift (5 to 15 ms) after which the end of the sound best repeats itself. */
	private static int repeatLength(float[] sound) {
		int best = 80;
		double bestScore = Double.NEGATIVE_INFINITY;
		for (int shift = 80; shift <= 240; shift++) {
			double same = 0, energy = 0.0001;
			for (int i = sound.length - 240; i < sound.length; i += 2) {
				same += sound[i] * sound[i - shift];
				energy += sound[i - shift] * sound[i - shift];
			}
			double score = same / Math.sqrt(energy);
			if (score > bestScore) {
				bestScore = score;
				best = shift;
			}
		}
		return best;
	}
}
