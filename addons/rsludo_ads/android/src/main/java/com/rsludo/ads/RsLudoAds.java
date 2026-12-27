package com.rsludo.ads;

import android.app.Activity;
import android.util.Log;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import com.google.android.gms.ads.AdError;
import com.google.android.gms.ads.AdRequest;
import com.google.android.gms.ads.FullScreenContentCallback;
import com.google.android.gms.ads.LoadAdError;
import com.google.android.gms.ads.MobileAds;
import com.google.android.gms.ads.RequestConfiguration;
import com.google.android.gms.ads.interstitial.InterstitialAd;
import com.google.android.gms.ads.interstitial.InterstitialAdLoadCallback;
import com.google.android.gms.ads.rewarded.RewardedAd;
import com.google.android.gms.ads.rewarded.RewardedAdLoadCallback;
import com.google.android.ump.ConsentInformation;
import com.google.android.ump.ConsentRequestParameters;
import com.google.android.ump.UserMessagingPlatform;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * RS Ludo's AdMob bridge: consent (Google UMP), one rewarded ad and one
 * interstitial ad, each loaded ahead of time and shown on request.
 * The game side is scripts/net/ads.gd (autoload "Ads").
 *
 * Every call from the game returns at once; results come back as signals.
 * Ads are loaded and shown on Android's UI thread, as the SDK requires.
 */
public class RsLudoAds extends GodotPlugin {
	private static final String TAG = "RsLudoAds";

	private final AtomicBoolean consentStarted = new AtomicBoolean(false);
	private final AtomicBoolean sdkStarted = new AtomicBoolean(false);
	private volatile boolean sdkReady = false;

	@Nullable private RewardedAd rewarded;
	@Nullable private InterstitialAd interstitial;
	private boolean rewardedLoading = false;
	private boolean interstitialLoading = false;

	public RsLudoAds(Godot godot) {
		super(godot);
	}

	@NonNull
	@Override
	public String getPluginName() {
		return "RsLudoAds";
	}

	@NonNull
	@Override
	public Set<SignalInfo> getPluginSignals() {
		Set<SignalInfo> signals = new HashSet<>();
		// can_request_ads, privacy_options_required, error ("" when none)
		signals.add(new SignalInfo("consent_finished", Boolean.class, Boolean.class, String.class));
		signals.add(new SignalInfo("sdk_ready"));
		signals.add(new SignalInfo("rewarded_loaded"));
		signals.add(new SignalInfo("rewarded_failed_to_load", Integer.class, String.class));
		signals.add(new SignalInfo("rewarded_earned", String.class, Integer.class));
		signals.add(new SignalInfo("rewarded_closed"));
		signals.add(new SignalInfo("rewarded_failed_to_show", String.class));
		signals.add(new SignalInfo("interstitial_loaded"));
		signals.add(new SignalInfo("interstitial_failed_to_load", Integer.class, String.class));
		signals.add(new SignalInfo("interstitial_closed"));
		signals.add(new SignalInfo("interstitial_failed_to_show", String.class));
		signals.add(new SignalInfo("privacy_options_closed", String.class));
		return signals;
	}

	/**
	 * Asks Google's consent service whether a consent message is needed here
	 * (only in regions with privacy laws such as the EEA and UK), shows it if so,
	 * then reports whether ads may be requested. Runs once per app start.
	 * debugGeography: 0 normal, 1 pretend to be in the EEA (test builds only).
	 */
	@UsedByGodot
	public void requestConsent(final int debugGeography, final String testDeviceHashedId) {
		final Activity activity = getActivity();
		if (activity == null || !consentStarted.compareAndSet(false, true)) {
			return;
		}
		runOnUiThread(() -> {
			final ConsentInformation info = UserMessagingPlatform.getConsentInformation(activity);
			ConsentRequestParameters.Builder params = new ConsentRequestParameters.Builder()
					.setTagForUnderAgeOfConsent(false);
			if (debugGeography == 1) {
				com.google.android.ump.ConsentDebugSettings.Builder debug =
						new com.google.android.ump.ConsentDebugSettings.Builder(activity)
								.setDebugGeography(com.google.android.ump.ConsentDebugSettings.DebugGeography.DEBUG_GEOGRAPHY_EEA);
				if (testDeviceHashedId != null && !testDeviceHashedId.isEmpty()) {
					debug.addTestDeviceHashedId(testDeviceHashedId);
				}
				params.setConsentDebugSettings(debug.build());
			}
			info.requestConsentInfoUpdate(activity, params.build(),
					() -> UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity, formError -> {
						emitSignal("consent_finished", info.canRequestAds(), privacyRequired(info),
								formError == null ? "" : formError.getMessage());
					}),
					requestError -> {
						// Offline or not configured: canRequestAds() keeps the last answer.
						emitSignal("consent_finished", info.canRequestAds(), privacyRequired(info),
								requestError.getMessage());
					});
		});
	}

	private static boolean privacyRequired(ConsentInformation info) {
		return info.getPrivacyOptionsRequirementStatus()
				== ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED;
	}

	/** Opens Google's form where the player can change their ad privacy choices. */
	@UsedByGodot
	public void showPrivacyOptions() {
		final Activity activity = getActivity();
		if (activity == null) {
			return;
		}
		runOnUiThread(() -> UserMessagingPlatform.showPrivacyOptionsForm(activity, formError ->
				emitSignal("privacy_options_closed", formError == null ? "" : formError.getMessage())));
	}

	/**
	 * Starts the AdMob SDK, off the main thread so the game does not stutter.
	 * maxContentRating: "G", "PG", "T" or "MA". testDeviceIds: comma separated.
	 */
	@UsedByGodot
	public void initialize(final String maxContentRating, final String testDeviceIds) {
		final Activity activity = getActivity();
		if (activity == null || !sdkStarted.compareAndSet(false, true)) {
			return;
		}
		RequestConfiguration.Builder config = MobileAds.getRequestConfiguration().toBuilder()
				.setTagForChildDirectedTreatment(RequestConfiguration.TAG_FOR_CHILD_DIRECTED_TREATMENT_FALSE)
				.setTagForUnderAgeOfConsent(RequestConfiguration.TAG_FOR_UNDER_AGE_OF_CONSENT_FALSE)
				.setMaxAdContentRating(rating(maxContentRating));
		if (testDeviceIds != null && !testDeviceIds.trim().isEmpty()) {
			java.util.List<String> ids = new java.util.ArrayList<>();
			for (String id : testDeviceIds.split(",")) {
				if (!id.trim().isEmpty()) {
					ids.add(id.trim());
				}
			}
			config.setTestDeviceIds(ids);
		}
		MobileAds.setRequestConfiguration(config.build());
		new Thread(() -> MobileAds.initialize(activity, status -> {
			sdkReady = true;
			emitSignal("sdk_ready");
		}), "RsLudoAdsInit").start();
	}

	private static String rating(String value) {
		if ("G".equals(value)) return RequestConfiguration.MAX_AD_CONTENT_RATING_G;
		if ("PG".equals(value)) return RequestConfiguration.MAX_AD_CONTENT_RATING_PG;
		if ("MA".equals(value)) return RequestConfiguration.MAX_AD_CONTENT_RATING_MA;
		return RequestConfiguration.MAX_AD_CONTENT_RATING_T;
	}

	@UsedByGodot
	public boolean isReady() {
		return sdkReady;
	}

	// ---------------------------------------------------------------- Rewarded

	@UsedByGodot
	public void loadRewarded(final String adUnitId) {
		final Activity activity = getActivity();
		if (activity == null || !sdkReady) {
			return;
		}
		runOnUiThread(() -> {
			if (rewarded != null || rewardedLoading) {
				return;
			}
			rewardedLoading = true;
			RewardedAd.load(activity, adUnitId, new AdRequest.Builder().build(), new RewardedAdLoadCallback() {
				@Override
				public void onAdLoaded(@NonNull RewardedAd ad) {
					rewardedLoading = false;
					rewarded = ad;
					emitSignal("rewarded_loaded");
				}

				@Override
				public void onAdFailedToLoad(@NonNull LoadAdError error) {
					rewardedLoading = false;
					rewarded = null;
					emitSignal("rewarded_failed_to_load", error.getCode(), error.getMessage());
				}
			});
		});
	}

	@UsedByGodot
	public boolean isRewardedLoaded() {
		return rewarded != null;
	}

	@UsedByGodot
	public void showRewarded() {
		final Activity activity = getActivity();
		if (activity == null) {
			return;
		}
		runOnUiThread(() -> {
			final RewardedAd ad = rewarded;
			if (ad == null) {
				emitSignal("rewarded_failed_to_show", "No ad is loaded yet");
				return;
			}
			rewarded = null;
			ad.setFullScreenContentCallback(new FullScreenContentCallback() {
				@Override
				public void onAdDismissedFullScreenContent() {
					emitSignal("rewarded_closed");
				}

				@Override
				public void onAdFailedToShowFullScreenContent(@NonNull AdError error) {
					emitSignal("rewarded_failed_to_show", error.getMessage());
				}
			});
			ad.show(activity, reward -> emitSignal("rewarded_earned", reward.getType(), reward.getAmount()));
		});
	}

	// ------------------------------------------------------------ Interstitial

	@UsedByGodot
	public void loadInterstitial(final String adUnitId) {
		final Activity activity = getActivity();
		if (activity == null || !sdkReady) {
			return;
		}
		runOnUiThread(() -> {
			if (interstitial != null || interstitialLoading) {
				return;
			}
			interstitialLoading = true;
			InterstitialAd.load(activity, adUnitId, new AdRequest.Builder().build(), new InterstitialAdLoadCallback() {
				@Override
				public void onAdLoaded(@NonNull InterstitialAd ad) {
					interstitialLoading = false;
					interstitial = ad;
					emitSignal("interstitial_loaded");
				}

				@Override
				public void onAdFailedToLoad(@NonNull LoadAdError error) {
					interstitialLoading = false;
					interstitial = null;
					emitSignal("interstitial_failed_to_load", error.getCode(), error.getMessage());
				}
			});
		});
	}

	@UsedByGodot
	public boolean isInterstitialLoaded() {
		return interstitial != null;
	}

	@UsedByGodot
	public void showInterstitial() {
		final Activity activity = getActivity();
		if (activity == null) {
			return;
		}
		runOnUiThread(() -> {
			final InterstitialAd ad = interstitial;
			if (ad == null) {
				emitSignal("interstitial_failed_to_show", "No ad is loaded yet");
				return;
			}
			interstitial = null;
			ad.setFullScreenContentCallback(new FullScreenContentCallback() {
				@Override
				public void onAdDismissedFullScreenContent() {
					emitSignal("interstitial_closed");
				}

				@Override
				public void onAdFailedToShowFullScreenContent(@NonNull AdError error) {
					emitSignal("interstitial_failed_to_show", error.getMessage());
				}
			});
			ad.show(activity);
		});
	}

	@Override
	public void onMainDestroy() {
		rewarded = null;
		interstitial = null;
		Log.d(TAG, "destroyed");
	}
}
