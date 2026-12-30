package com.rsludo.reminders;

import android.app.AlarmManager;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.HashMap;
import java.util.Map;

/** The planned reminders. Kept on the phone, because a restart forgets its alarms. */
final class ReminderStore {
	private static final String FILE = "rsludo_reminders";

	private ReminderStore() {}

	private static SharedPreferences prefs(Context context) {
		return context.getSharedPreferences(FILE, Context.MODE_PRIVATE);
	}

	static void add(Context context, int id, long atMs, String title, String text) {
		try {
			JSONObject entry = new JSONObject().put("at", atMs).put("title", title).put("text", text);
			prefs(context).edit().putString(String.valueOf(id), entry.toString()).apply();
			setAlarm(context, id, atMs);
		} catch (JSONException e) {
			// Only a broken text could cause this; then there is no reminder.
		}
	}

	/** Takes the reminder out of the plan and returns it, or null if it was cancelled. */
	static JSONObject take(Context context, int id) {
		String saved = prefs(context).getString(String.valueOf(id), null);
		if (saved == null) {
			return null;
		}
		prefs(context).edit().remove(String.valueOf(id)).apply();
		try {
			return new JSONObject(saved);
		} catch (JSONException e) {
			return null;
		}
	}

	static void clear(Context context) {
		AlarmManager alarms = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
		for (String key : prefs(context).getAll().keySet()) {
			alarms.cancel(alarmIntent(context, Integer.parseInt(key)));
		}
		prefs(context).edit().clear().apply();
		((NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE)).cancel(ReminderReceiver.NOTIFICATION);
	}

	/** After a phone restart. Reminders whose time passed meanwhile are dropped. */
	static void setAlarmsAgain(Context context) {
		Map<String, ?> all = new HashMap<>(prefs(context).getAll());
		for (Map.Entry<String, ?> entry : all.entrySet()) {
			int id = Integer.parseInt(entry.getKey());
			long at = 0;
			try {
				at = new JSONObject(String.valueOf(entry.getValue())).getLong("at");
			} catch (JSONException e) {
				// Unreadable: treated as past.
			}
			if (at > System.currentTimeMillis()) {
				setAlarm(context, id, at);
			} else {
				take(context, id);
			}
		}
	}

	/** Not to the second: Android may group it with others to save battery. */
	private static void setAlarm(Context context, int id, long atMs) {
		AlarmManager alarms = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
		alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, alarmIntent(context, id));
	}

	private static PendingIntent alarmIntent(Context context, int id) {
		Intent intent = new Intent(context, ReminderReceiver.class).setAction(ReminderReceiver.SHOW).putExtra("id", id);
		return PendingIntent.getBroadcast(context, id, intent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
	}
}
