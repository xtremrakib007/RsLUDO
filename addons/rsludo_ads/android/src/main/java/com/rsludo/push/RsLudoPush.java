package com.rsludo.push;

import android.Manifest;
import android.app.Activity;
import android.app.NotificationManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;

import androidx.annotation.NonNull;

import com.google.firebase.FirebaseApp;
import com.google.firebase.messaging.FirebaseMessaging;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

/**
 * Friends' invites while the game is closed, through Firebase Cloud Messaging. The game
 * side is scripts/net/invite_alerts.gd (autoload "InviteAlerts"); InviteMessages shows
 * them. Nothing is set up with Firebase until the player turns invites on.
 */
public class RsLudoPush extends GodotPlugin {
	private static final int PERMISSION_REQUEST = 7302;

	public RsLudoPush(Godot godot) {
		super(godot);
	}

	@NonNull
	@Override
	public String getPluginName() {
		return "RsLudoPush";
	}

	@NonNull
	@Override
	public Set<SignalInfo> getPluginSignals() {
		return new HashSet<>(Arrays.asList(
				new SignalInfo("permission_answered", Boolean.class),
				new SignalInfo("token_ready", String.class)));
	}

	/** False in builds without the Firebase app's details (src/debug and src/release, res/values/firebase.xml). */
	@UsedByGodot
	public boolean available() {
		Activity activity = getActivity();
		return activity != null && !FirebaseApp.getApps(activity.getApplicationContext()).isEmpty();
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

	/** Answers with "token_ready": where Firebase finds this phone, or "" when it cannot say. */
	@UsedByGodot
	public void requestToken() {
		if (!available()) {
			emitSignal("token_ready", "");
			return;
		}
		FirebaseMessaging.getInstance().getToken().addOnCompleteListener(task ->
				emitSignal("token_ready", task.isSuccessful() && task.getResult() != null ? task.getResult() : ""));
	}

	/** Messages to the old token no longer arrive, even if the game's server never hears of it. */
	@UsedByGodot
	public void deleteToken() {
		if (available()) {
			FirebaseMessaging.getInstance().deleteToken();
		}
	}

	/** The words on the notification, in the player's language; %s is the friend's name. */
	@UsedByGodot
	public void setTexts(String title, String text, String partyText) {
		Activity activity = getActivity();
		if (activity != null) {
			InviteMessages.saveTexts(activity.getApplicationContext(), title, text, partyText);
		}
	}

	@Override
	public void onMainResume() {
		InviteMessages.gameOnScreen = true;
	}

	@Override
	public void onMainPause() {
		InviteMessages.gameOnScreen = false;
	}

	@Override
	public void onMainDestroy() {
		InviteMessages.gameOnScreen = false;
	}
}
