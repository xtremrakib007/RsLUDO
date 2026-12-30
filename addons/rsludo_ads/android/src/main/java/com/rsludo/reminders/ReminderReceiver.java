package com.rsludo.reminders;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

import org.json.JSONObject;

/** Shows a reminder when its time comes, and sets the alarms again after a restart. */
public class ReminderReceiver extends BroadcastReceiver {
	static final String SHOW = "com.rsludo.reminders.SHOW";
	/** Its own number, so that a friend's invite (com.rsludo.push) stays when reminders go. */
	static final int NOTIFICATION = 1;
	private static final String CHANNEL = "reminders";

	@Override
	public void onReceive(Context context, Intent intent) {
		if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
			ReminderStore.setAlarmsAgain(context);
		} else if (SHOW.equals(intent.getAction())) {
			int id = intent.getIntExtra("id", 0);
			JSONObject reminder = ReminderStore.take(context, id);
			if (reminder != null) {
				show(context, id, reminder.optString("title"), reminder.optString("text"));
			}
		}
	}

	private static void show(Context context, int id, String title, String text) {
		NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
		if (manager == null || !manager.areNotificationsEnabled()) {
			return;
		}
		Notification.Builder builder;
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
			manager.createNotificationChannel(new NotificationChannel(CHANNEL, "Reminders", NotificationManager.IMPORTANCE_DEFAULT));
			builder = new Notification.Builder(context, CHANNEL);
		} else {
			builder = new Notification.Builder(context);
		}
		builder.setSmallIcon(com.rsludo.ads.R.drawable.rsludo_reminder)
				.setColor(0xFF2A4BC0)
				.setContentTitle(title)
				.setContentText(text)
				.setStyle(new Notification.BigTextStyle().bigText(text))
				.setAutoCancel(true);
		Intent open = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
		if (open != null) {
			builder.setContentIntent(PendingIntent.getActivity(context, id, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
		}
		// One reminder at a time: a newer one takes the place of the last.
		manager.notify(NOTIFICATION, builder.build());
	}
}
