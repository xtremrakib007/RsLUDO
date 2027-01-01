package com.rsludo.voice;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.MediaRecorder;
import android.media.audiofx.AcousticEchoCanceler;
import android.media.audiofx.AutomaticGainControl;
import android.media.audiofx.NoiseSuppressor;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.util.Log;

import androidx.annotation.NonNull;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * Voice chat sound, as in a phone call: the phone takes echo and noise out of the
 * microphone, and recording and playing run on threads of their own, so a busy game
 * makes no holes in the voices. The game side is scripts/net/voice_device.gd
 * (VoiceDevice). Sound is 16 kHz mono; none of it is stored.
 */
public class RsLudoVoice extends GodotPlugin {
	private static final String TAG = "RsLudoVoice";
	private static final int RATE = VoiceMixer.RATE;
	/** 20 ms. */
	private static final int BLOCK = RATE / 50;
	/** Recorded sound older than this is no longer live. */
	private static final int MOST_KEPT = RATE * 6 / 10;
	/** The player closes after this many blocks without a voice. */
	private static final int QUIET_BLOCKS = 250;

	private final VoiceMixer mixer = new VoiceMixer();
	private final Handler main = new Handler(Looper.getMainLooper());
	private final Object lock = new Object();

	// Guarded by lock.
	private boolean micWanted;
	private boolean paused;
	private String state = "idle";
	private Recorder recorder;
	private Speaker speaker;
	private boolean callMode;
	private boolean watchingDevices;
	private final float[] kept = new float[MOST_KEPT];
	private int keptFrom;
	private int keptCount;

	public RsLudoVoice(Godot godot) {
		super(godot);
	}

	@NonNull
	@Override
	public String getPluginName() {
		return "RsLudoVoice";
	}

	// --- Microphone ----------------------------------------------------------

	/** The game asks for the microphone permission first. */
	@UsedByGodot
	public void startMic() {
		synchronized (lock) {
			micWanted = true;
			openMic();
		}
	}

	@UsedByGodot
	public void stopMic() {
		synchronized (lock) {
			micWanted = false;
			closeMic();
			state = "idle";
		}
	}

	/** "idle", "on", or the browsers' name for what is wrong (VoiceMic.web_problem). */
	@UsedByGodot
	public String micState() {
		synchronized (lock) {
			return state;
		}
	}

	/** Sound recorded since the last call. */
	@UsedByGodot
	public float[] read() {
		synchronized (lock) {
			float[] out = new float[keptCount];
			for (int i = 0; i < keptCount; i++) {
				out[i] = kept[(keptFrom + i) % MOST_KEPT];
			}
			keptCount = 0;
			return out;
		}
	}

	/** False when other voices may be heard in the recording. */
	@UsedByGodot
	public boolean cancelsEcho() {
		synchronized (lock) {
			return recorder != null && (recorder.echo != null || !callMode);
		}
	}

	private void openMic() {
		if (recorder != null || paused) {
			return;
		}
		Activity activity = getActivity();
		if (activity == null || activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
			state = "NotAllowedError";
			return;
		}
		watchDevices(true);
		route();
		keptCount = 0;
		Recorder made = new Recorder();
		if (!made.open()) {
			state = "NotReadableError";
			watchDevices(false);
			setCallMode(false);
			return;
		}
		recorder = made;
		state = "on";
		made.start();
	}

	private void closeMic() {
		if (recorder != null) {
			recorder.running = false;
			recorder = null;
		}
		keptCount = 0;
		watchDevices(false);
		setCallMode(false);
	}

	private final class Recorder extends Thread {
		volatile boolean running = true;
		AudioRecord record;
		AcousticEchoCanceler echo;
		NoiseSuppressor noise;
		AutomaticGainControl loudness;

		Recorder() {
			super("RsLudoMic");
		}

		@SuppressLint("MissingPermission") // openMic() checked it.
		boolean open() {
			int least = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
			int size = Math.max(least, BLOCK * 2 * 8);
			// The microphone of calls first; a few phones only have the plain one.
			for (int source : new int[] {MediaRecorder.AudioSource.VOICE_COMMUNICATION, MediaRecorder.AudioSource.MIC}) {
				try {
					record = new AudioRecord(source, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size);
					if (record.getState() == AudioRecord.STATE_INITIALIZED) {
						addEffects(record.getAudioSessionId());
						record.startRecording();
						if (record.getRecordingState() == AudioRecord.RECORDSTATE_RECORDING) {
							return true;
						}
					}
				} catch (IllegalArgumentException | IllegalStateException | SecurityException e) {
					Log.w(TAG, "The microphone could not be opened", e);
				}
				release();
			}
			return false;
		}

		private void addEffects(int session) {
			try {
				if (AcousticEchoCanceler.isAvailable()) {
					echo = AcousticEchoCanceler.create(session);
					if (echo != null) {
						echo.setEnabled(true);
						if (!echo.getEnabled()) {
							echo.release();
							echo = null;
						}
					}
				}
				if (NoiseSuppressor.isAvailable()) {
					noise = NoiseSuppressor.create(session);
					if (noise != null) {
						noise.setEnabled(true);
					}
				}
				if (AutomaticGainControl.isAvailable()) {
					loudness = AutomaticGainControl.create(session);
					if (loudness != null) {
						loudness.setEnabled(true);
					}
				}
			} catch (RuntimeException e) {
				Log.w(TAG, "The phone's voice clean-up could not be used", e);
			}
		}

		private void release() {
			if (echo != null) {
				echo.release();
				echo = null;
			}
			if (noise != null) {
				noise.release();
				noise = null;
			}
			if (loudness != null) {
				loudness.release();
				loudness = null;
			}
			if (record != null) {
				record.release();
				record = null;
			}
		}

		@Override
		public void run() {
			Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
			short[] block = new short[BLOCK];
			while (running) {
				int count = record.read(block, 0, block.length);
				if (count < 0) {
					break;
				}
				synchronized (lock) {
					if (!running) {
						break;
					}
					for (int i = 0; i < count; i++) {
						if (keptCount == MOST_KEPT) {
							keptFrom = (keptFrom + 1) % MOST_KEPT;
							keptCount--;
						}
						kept[(keptFrom + keptCount++) % MOST_KEPT] = block[i] / 32768f;
					}
				}
			}
			synchronized (lock) {
				release();
				if (recorder == this) { // The phone took the microphone away.
					recorder = null;
					closeMic();
					state = "NotReadableError";
				}
			}
		}
	}

	// --- Voices --------------------------------------------------------------

	@UsedByGodot
	public void play(String id, float[] samples) {
		synchronized (lock) {
			if (paused) {
				return;
			}
			mixer.add(id, samples);
			if (speaker == null) {
				speaker = new Speaker(callMode);
				speaker.start();
			}
		}
	}

	@UsedByGodot
	public double waitingMs(String id) {
		return mixer.waitingMs(id);
	}

	@UsedByGodot
	public void stop(String id) {
		mixer.remove(id);
	}

	private void closeSpeaker() {
		if (speaker != null) {
			speaker.running = false;
			speaker = null;
		}
	}

	private final class Speaker extends Thread {
		volatile boolean running = true;
		private final boolean call;

		Speaker(boolean call) {
			super("RsLudoVoices");
			this.call = call;
		}

		private AudioTrack open() {
			int least = AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT);
			AudioTrack track = new AudioTrack(
				new AudioAttributes.Builder()
					.setUsage(call ? AudioAttributes.USAGE_VOICE_COMMUNICATION : AudioAttributes.USAGE_GAME)
					.setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
					.build(),
				new AudioFormat.Builder()
					.setSampleRate(RATE)
					.setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
					.setEncoding(AudioFormat.ENCODING_PCM_16BIT)
					.build(),
				Math.max(least, BLOCK * 2 * 3), AudioTrack.MODE_STREAM, AudioManager.AUDIO_SESSION_ID_GENERATE);
			track.play();
			return track;
		}

		@Override
		public void run() {
			Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
			AudioTrack track = null;
			try {
				track = open();
				short[] block = new short[BLOCK];
				int quiet = 0;
				while (running) {
					quiet = mixer.mix(block) ? 0 : quiet + 1;
					if (quiet > QUIET_BLOCKS) {
						synchronized (lock) {
							// A voice may have come just now.
							if (!mixer.mix(block)) {
								if (speaker == this) {
									speaker = null;
								}
								break;
							}
						}
						quiet = 0;
					}
					// Waits until there is room: this is what keeps the time.
					if (track.write(block, 0, block.length) < 0) {
						break;
					}
				}
			} catch (IllegalArgumentException | IllegalStateException | UnsupportedOperationException e) {
				Log.w(TAG, "Voices could not be played", e);
			} finally {
				if (track != null) {
					track.release();
				}
				synchronized (lock) {
					if (speaker == this) { // Tries again with the next piece of a voice.
						speaker = null;
						mixer.clear();
					}
				}
			}
		}
	}

	// --- Loudspeaker, headset and echo ---------------------------------------

	private AudioManager audio() {
		Activity activity = getActivity();
		return activity == null ? null : (AudioManager) activity.getApplicationContext().getSystemService(Context.AUDIO_SERVICE);
	}

	private static boolean isHeadset(int type) {
		switch (type) {
			case AudioDeviceInfo.TYPE_WIRED_HEADSET:
			case AudioDeviceInfo.TYPE_WIRED_HEADPHONES:
			case AudioDeviceInfo.TYPE_USB_HEADSET:
			case AudioDeviceInfo.TYPE_USB_DEVICE:
			case AudioDeviceInfo.TYPE_BLUETOOTH_A2DP:
			case AudioDeviceInfo.TYPE_BLUETOOTH_SCO:
			case AudioDeviceInfo.TYPE_HEARING_AID:
			case 26: // TYPE_BLE_HEADSET
				return true;
			default:
				return false;
		}
	}

	/**
	 * While the microphone is on, the loudspeaker is used as in a hands-free call: only then
	 * do phones take its echo out. With a headset there is no echo, and it stays as it is.
	 */
	private void route() {
		AudioManager manager = audio();
		if (manager == null) {
			return;
		}
		boolean headset = false;
		for (AudioDeviceInfo device : manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
			headset |= isHeadset(device.getType());
		}
		setCallMode(!headset);
	}

	@SuppressWarnings("deprecation") // setSpeakerphoneOn: the only way before Android 12.
	private void setCallMode(boolean on) {
		AudioManager manager = audio();
		if (on == callMode || manager == null) {
			return;
		}
		callMode = on;
		try {
			if (on) {
				manager.setMode(AudioManager.MODE_IN_COMMUNICATION);
				if (Build.VERSION.SDK_INT >= 31) {
					for (AudioDeviceInfo device : manager.getAvailableCommunicationDevices()) {
						if (device.getType() == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) {
							manager.setCommunicationDevice(device);
							break;
						}
					}
				} else {
					manager.setSpeakerphoneOn(true);
				}
			} else {
				if (Build.VERSION.SDK_INT >= 31) {
					manager.clearCommunicationDevice();
				} else {
					manager.setSpeakerphoneOn(false);
				}
				manager.setMode(AudioManager.MODE_NORMAL);
			}
		} catch (RuntimeException e) {
			Log.w(TAG, "The sound could not be switched", e);
		}
		// Voices go on in a player for the new way; what still waits is kept.
		if (speaker != null) {
			closeSpeaker();
			speaker = new Speaker(on);
			speaker.start();
		}
	}

	private final AudioDeviceCallback deviceWatcher = new AudioDeviceCallback() {
		@Override
		public void onAudioDevicesAdded(AudioDeviceInfo[] added) {
			changed();
		}

		@Override
		public void onAudioDevicesRemoved(AudioDeviceInfo[] removed) {
			changed();
		}

		private void changed() {
			synchronized (lock) {
				if (recorder != null) {
					route();
				}
			}
		}
	};

	private void watchDevices(boolean on) {
		AudioManager manager = audio();
		if (on == watchingDevices || manager == null) {
			return;
		}
		watchingDevices = on;
		if (on) {
			manager.registerAudioDeviceCallback(deviceWatcher, main);
		} else {
			manager.unregisterAudioDeviceCallback(deviceWatcher);
		}
	}

	// --- The app itself ------------------------------------------------------

	/** In the background nothing is recorded or played, and other apps get their sound back. */
	@Override
	public void onMainPause() {
		synchronized (lock) {
			paused = true;
			closeMic();
			closeSpeaker();
			mixer.clear();
		}
	}

	@Override
	public void onMainResume() {
		synchronized (lock) {
			paused = false;
			if (micWanted) {
				openMic();
			}
		}
	}

	@Override
	public void onMainDestroy() {
		synchronized (lock) {
			micWanted = false;
			closeMic();
			closeSpeaker();
			mixer.clear();
		}
	}
}
