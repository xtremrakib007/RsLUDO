package com.rsludo.share;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import android.util.Log;

import androidx.annotation.NonNull;
import androidx.core.content.FileProvider;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;

/**
 * Opens Android's share sheet with a picture. The game side is
 * scripts/net/picture_share.gd (PictureShare).
 */
public class RsLudoShare extends GodotPlugin {
	private static final String TAG = "RsLudoShare";

	public RsLudoShare(Godot godot) {
		super(godot);
	}

	@NonNull
	@Override
	public String getPluginName() {
		return "RsLudoShare";
	}

	/** False when the picture could not be prepared. */
	@UsedByGodot
	public boolean sharePicture(byte[] png, String text, String title) {
		final Activity activity = getActivity();
		if (activity == null || png == null || png.length == 0) {
			return false;
		}
		final Uri uri;
		try {
			File folder = new File(activity.getCacheDir(), "rsludo_shared");
			if (!folder.isDirectory() && !folder.mkdirs()) {
				return false;
			}
			// One file, written over each time, so they never pile up.
			File file = new File(folder, "rs-ludo-win.png");
			try (FileOutputStream out = new FileOutputStream(file)) {
				out.write(png);
			}
			uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".rsludo.share", file);
		} catch (IOException | IllegalArgumentException e) {
			Log.w(TAG, "The picture could not be prepared", e);
			return false;
		}
		Intent send = new Intent(Intent.ACTION_SEND);
		send.setType("image/png");
		send.putExtra(Intent.EXTRA_STREAM, uri);
		send.putExtra(Intent.EXTRA_TEXT, text);
		// Also lets the share sheet itself show the picture.
		send.setClipData(ClipData.newRawUri(null, uri));
		send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
		final Intent chooser = Intent.createChooser(send, title);
		activity.runOnUiThread(() -> {
			try {
				activity.startActivity(chooser);
			} catch (ActivityNotFoundException e) {
				Log.w(TAG, "No app can share a picture", e);
			}
		});
		return true;
	}
}
