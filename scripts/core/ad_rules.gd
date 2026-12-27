class_name AdRules
extends RefCounted
## How often RsLUDO shows ads and what a watched video pays. Pure functions;
## the Ads autoload (scripts/net/ads.gd) keeps the counters.
##
## Ads only show on the Android app, never on the web game, never during a
## turn, and never in an online match or a tournament.

## Coins for watching a video from Rewards > Free coins, and how many a day.
const FREE_COINS := 50
const FREE_PER_DAY := 5
## After a match, a video can double the coins that match gave, up to this
## many times a day, and never more than DOUBLE_MAX coins at once.
const DOUBLE_PER_DAY := 10
const DOUBLE_MAX := 100

## A full-screen ad between matches: at most one every INTERSTITIAL_EVERY
## finished matches, at least INTERSTITIAL_GAP_S seconds apart, and none in the
## first FIRST_AD_AFTER_S seconds after the app opens.
const INTERSTITIAL_EVERY := 3
const INTERSTITIAL_GAP_S := 240
const FIRST_AD_AFTER_S := 180
## No full-screen ad straight after the player chose to watch a video.
const AFTER_VIDEO_GAP_S := 120


## Videos left today for a daily limit: saved_day/count are what was stored.
static func left_today(day: int, saved_day: int, count: int, per_day: int) -> int:
	if day != saved_day:
		return per_day
	return maxi(0, per_day - count)


## Coins a "double your coins" video adds for a match that gave match_coins.
## 0 when the match gave nothing or was a tournament match.
static func double_amount(match_coins: int, tournament: bool) -> int:
	if tournament or match_coins <= 0:
		return 0
	return mini(match_coins, DOUBLE_MAX)


## True when leaving the result screen may show a full-screen ad.
## now_s, opened_s, last_ad_s, last_video_s: seconds on one clock (last_* 0 = never).
static func interstitial_due(matches_since: int, now_s: float, opened_s: float, last_ad_s: float, last_video_s: float) -> bool:
	if matches_since < INTERSTITIAL_EVERY:
		return false
	if now_s - opened_s < FIRST_AD_AFTER_S:
		return false
	if last_ad_s > 0.0 and now_s - last_ad_s < INTERSTITIAL_GAP_S:
		return false
	if last_video_s > 0.0 and now_s - last_video_s < AFTER_VIDEO_GAP_S:
		return false
	return true


## Seconds to wait before trying again after the n-th failed load in a row (1-based).
static func retry_delay(failures: int) -> float:
	return minf(30.0 * pow(2.0, maxf(0.0, failures - 1.0)), 600.0)


## Ad IDs look like ca-app-pub-<16 digits>~<10 digits> (app) or /<10 digits> (ad unit).
static func valid_app_id(id: String) -> bool:
	return _matches(id, "^ca-app-pub-\\d{16}~\\d{10}$")


static func valid_unit_id(id: String) -> bool:
	return _matches(id, "^ca-app-pub-\\d{16}/\\d{10}$")


static func _matches(text: String, pattern: String) -> bool:
	var regex := RegEx.new()
	regex.compile(pattern)
	return regex.search(text) != null
