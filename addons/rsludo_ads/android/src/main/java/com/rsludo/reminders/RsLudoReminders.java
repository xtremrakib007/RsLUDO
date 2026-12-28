package com.rsludo.reminders;

import android.Manifest;
import android.app.Activity;
import android.app.NotificationManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;

import androidx.annotation.NonNull;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.util.Collections;
import java.util.Set;

/**
 * Reminders the phone shows itself at a set time, such as "Your daily bonus is
 * ready". Nothing is sent over the network. The game side, which decides what to
 * show and when, is scripts/net/reminders.gd (autoload "Reminders").
 */
public class RsLudoReminders extends GodotPlugin {
	private static final int PERMISSION_REQUEST = 7301;

	public RsLudoReminders(Godot godot) {
		super(godot);
	}

	@NonNull
	@Override
	public String getPluginName() {
		return "RsLudoReminders";
	}

	@NonNull
	@Override
	public Set<SignalInfo> getPluginSignals() {
		return Collections.singleton(new SignalInfo("permission_answered", Boolean.class));
	}

	/** Does Android let the app show notifications now? */
	@UsedByGodot
	public boolean allowed() {
		Activity activity = getActivity();
		if (activity == null) {
			return false;
		}
		NotificationManager manager = (NotificationManager) activity.getSystemService(Context.NOTIFICATION_SERVICE);
		return manager != null && manager.areNotificationsEnabled();
	}

	/** Asks the player (Android 13 and newer; older versions allow it from the start). */
	@UsedByGodot
	public void askPermission() {
		final Activity activity = getActivity();
		if (activity == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || allowed()) {
			emitSignal("permission_answered", allowed());
			return;
		}
		activity.runOnUiThread(() -> activity.requestPermissions(new String[] {Manifest.permission.POST_NOTIFICATIONS}, PERMISSION_REQUEST));
	}

	@Override
	public void onMainRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
		if (requestCode == PERMISSION_REQUEST) {
			emitSignal("permission_answered", grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED);
		}
	}

	/** Shows a notification in `seconds` from now, also when the app is closed. */
	@UsedByGodot
	public void schedule(int id, int seconds, String title, String text) {
		Activity activity = getActivity();
		if (activity != null) {
			ReminderStore.add(activity.getApplicationContext(), id, System.currentTimeMillis() + seconds * 1000L, title, text);
		}
	}

	/** Forgets all reminders and takes away the ones on the screen. */
	@UsedByGodot
	public void cancelAll() {
		Activity activity = getActivity();
		if (activity != null) {
			ReminderStore.clear(activity.getApplicationContext());
		}
	}
}
