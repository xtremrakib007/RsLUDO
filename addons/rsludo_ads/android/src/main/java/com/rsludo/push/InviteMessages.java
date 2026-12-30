package com.rsludo.push;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Build;

import androidx.annotation.NonNull;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

import java.util.Map;

/** Shows a friend's invite. Tapping it opens the game at rsludo://join/CODE, like an invite link. */
public class InviteMessages extends FirebaseMessagingService {
	private static final String CHANNEL = "invites";
	private static final String FILE = "rsludo_push";
	/** As long as the server keeps an invite for a phone that is off (server/src/push.js). */
	private static final long SHOWN_MS = 10 * 60 * 1000L;
	/** The game shows invites itself while it is on the screen. */
	static volatile boolean gameOnScreen = false;

	static void saveTexts(Context context, String title, String text, String partyText) {
		prefs(context).edit().putString("title", title).putString("text", text).putString("party", partyText).apply();
	}

	private static SharedPreferences prefs(Context context) {
		return context.getSharedPreferences(FILE, Context.MODE_PRIVATE);
	}

	@Override
	public void onMessageReceived(@NonNull RemoteMessage message) {
		Map<String, String> data = message.getData();
		String code = data.get("code");
		String from = data.get("from");
		if (gameOnScreen || !"invite".equals(data.get("kind")) || from == null || code == null || !code.matches("[A-Z0-9]{8}")) {
			return;
		}
		show(this, code, from, "1".equals(data.get("party")));
	}

	private static void show(Context context, String code, String from, boolean party) {
		NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
		if (manager == null || !manager.areNotificationsEnabled()) {
			return;
		}
		SharedPreferences words = prefs(context);
		String title = words.getString("title", "%s invited you").replace("%s", from);
		String text = party ? words.getString("party", "Tap to team up in RS Ludo.") : words.getString("text", "Tap to play Ludo together.");
		Notification.Builder builder;
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
			manager.createNotificationChannel(new NotificationChannel(CHANNEL, "Friends' invites", NotificationManager.IMPORTANCE_HIGH));
			builder = new Notification.Builder(context, CHANNEL).setTimeoutAfter(SHOWN_MS);
		} else {
			builder = new Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL);
		}
		Intent open = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
		if (open == null) {
			return;
		}
		open.setAction(Intent.ACTION_VIEW).setData(Uri.parse("rsludo://join/" + code));
		builder.setSmallIcon(com.rsludo.ads.R.drawable.rsludo_reminder)
				.setColor(0xFF2A4BC0)
				.setContentTitle(title)
				.setContentText(text)
				.setAutoCancel(true)
				.setContentIntent(PendingIntent.getActivity(context, 2, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
		// The latest invite takes the place of the one before.
		manager.notify(2, builder.build());
	}
}
