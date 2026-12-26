extends Node
## Coin packs through Google Play Billing (Android app from the Play Store only).
##
## Uses the GodotGooglePlayBilling Android plugin when the app was built with it
## (the "Android Release" Gradle build, see addons/rsludo_billing). Everywhere else
## (web, desktop, the debug APK) is_supported() is false and the shop shows that
## coin packs are sold in the Android app.
##
## A purchase goes: Google Play takes the payment -> the purchase token goes to the
## server -> the server checks it with Google and adds the coins to the account ->
## only then is the purchase consumed here. If anything in between fails (no
## connection, app closed), the purchase is still waiting in Google Play and is sent
## again the next time the app starts or reconnects, so coins are never lost. Google
## refunds a purchase by itself if it is never confirmed within three days.

signal products_changed
## A short line for the shop screen: "", or what is happening with a purchase.
signal status_changed(text: String)

const SINGLETON := "GodotGooglePlayBilling"
## Matches the Play Billing library: Purchase.PurchaseState.
const PURCHASED := 1
const PENDING := 2
## BillingResponseCode values used here.
const OK := 0
const USER_CANCELED := 1
const ITEM_ALREADY_OWNED := 7
## Server answers after which a purchase is left alone (never consumed here): Google
## refunds it after three days, since no coins were added for it.
const FINAL_FAILURES := ["PURCHASE_NOT_FOUND", "PURCHASE_NOT_COMPLETED", "PURCHASE_ALREADY_USED", "PURCHASE_WRONG_ACCOUNT", "UNKNOWN_PRODUCT", "INVALID_PURCHASE"]

var _plugin: Object = null
var _connected := false
## product_id -> formatted price from Google Play ("RM 4.90").
var prices: Dictionary = {}
## Purchase tokens paid for and waiting for the server: token -> product_id.
var _waiting: Dictionary = {}
## Tokens the server has refused for good; not sent again this session.
var _refused: Dictionary = {}
var status := ""


func _ready() -> void:
	if not Engine.has_singleton(SINGLETON):
		return
	_plugin = Engine.get_singleton(SINGLETON)
	_plugin.initPlugin()
	_plugin.connect("connected", _on_connected)
	_plugin.connect("disconnected", _on_disconnected)
	_plugin.connect("connect_error", _on_connect_error)
	_plugin.connect("query_product_details_response", _on_products)
	_plugin.connect("query_purchases_response", _on_purchases_listed)
	_plugin.connect("on_purchase_updated", _on_purchase_updated)
	_plugin.connect("consume_purchase_response", _on_consumed)
	OnlineService.message_received.connect(_on_server_message)
	_plugin.startConnection()


## True in the Android app built with Google Play Billing.
func is_supported() -> bool:
	return _plugin != null


func is_ready() -> bool:
	return _plugin != null and _connected


func price_of(product_id: String) -> String:
	return str(prices.get(product_id, ""))


## Opens Google Play's payment sheet for a coin pack. Needs a signed-in account,
## because the coins are kept with it on the server.
func buy(product_id: String) -> bool:
	if not is_ready() or not prices.has(product_id):
		_set_status("Google Play is not ready yet. Try again in a moment.")
		return false
	if not OnlineService.is_signed_in() or OnlineService.play_account_ref.is_empty():
		_set_status("Sign in first, so the coins are kept with your account.")
		return false
	_plugin.setObfuscatedAccountId(OnlineService.play_account_ref)
	var result: Variant = _plugin.purchase(product_id, false)
	if result is Dictionary and int(result.get("response_code", OK)) != OK:
		_set_status("Google Play could not open the payment. Try again.")
		return false
	_set_status("")
	return true


func _on_connected() -> void:
	_connected = true
	var ids := PackedStringArray()
	for pack in Rewards.COIN_PACKS:
		ids.append(str(pack.product_id))
	_plugin.queryProductDetails(ids, "inapp")
	# Purchases paid earlier but not finished (app closed, no connection): finish them now.
	_plugin.queryPurchases("inapp")


func _on_disconnected() -> void:
	_connected = false


func _on_connect_error(_code: int, _message: String) -> void:
	_connected = false


func _on_products(response: Dictionary) -> void:
	if int(response.get("response_code", -1)) != OK:
		return
	for details in response.get("product_details", []):
		if not details is Dictionary:
			continue
		var offer: Variant = details.get("one_time_purchase_offer_details")
		if offer is Dictionary:
			prices[str(details.get("product_id", ""))] = str(offer.get("formatted_price", ""))
	products_changed.emit()


func _on_purchases_listed(response: Dictionary) -> void:
	if int(response.get("response_code", -1)) == OK:
		_take_purchases(response.get("purchases", []))


func _on_purchase_updated(response: Dictionary) -> void:
	var code := int(response.get("response_code", -1))
	if code == OK:
		_take_purchases(response.get("purchases", []))
	elif code == USER_CANCELED:
		_set_status("")
	elif code == ITEM_ALREADY_OWNED:
		# An earlier purchase of this pack is not finished yet: finish it first.
		_plugin.queryPurchases("inapp")
	else:
		_set_status("The purchase did not go through. You were not charged.")


func _take_purchases(purchases: Variant) -> void:
	if not purchases is Array:
		return
	for purchase in purchases:
		if not purchase is Dictionary:
			continue
		var token := str(purchase.get("purchase_token", ""))
		var ids: Variant = purchase.get("product_ids", [])
		var product_id := str(ids[0]) if (ids is Array or ids is PackedStringArray) and ids.size() > 0 else ""
		if token.is_empty() or Rewards.coin_pack(product_id).is_empty() or _refused.has(token):
			continue
		var state := int(purchase.get("purchase_state", 0))
		if state == PENDING:
			_set_status("Your payment is being processed. The coins arrive when Google Play confirms it.")
		elif state == PURCHASED:
			_waiting[token] = product_id
	_send_waiting()


## Sends paid purchases to the server (when signed in and connected).
func _send_waiting() -> void:
	if _waiting.is_empty() or not OnlineService.is_signed_in() or not OnlineService.is_connected_to_server():
		return
	_set_status("Adding your coins…")
	for token in _waiting:
		OnlineService.send_coin_purchase(str(_waiting[token]), str(token))


func _on_server_message(message: Dictionary) -> void:
	var kind := str(message.get("type", ""))
	var token := str(message.get("purchase_token", ""))
	if kind == "WALLET":
		# Signed in and connected (again): purchases still waiting can go to the server now.
		_send_waiting()
	elif kind == "COIN_PURCHASE_DONE" and _waiting.has(token):
		_waiting.erase(token)
		# The coins are on the account: finish the purchase in Google Play.
		_plugin.consumePurchase(token)
		var added := int(message.get("coins", 0))
		_set_status("+%d coins added to your account." % added if added > 0 else "")
	elif kind == "ERROR" and str(message.get("request", "")) == "COIN_PURCHASE" and _waiting.has(token):
		var reason := str(message.get("reason", ""))
		if reason in FINAL_FAILURES:
			_waiting.erase(token)
			_refused[token] = true
		elif reason == "PURCHASE_PENDING":
			_waiting.erase(token)
		# Others (Google Play or the server unreachable) are tried again on the next connection.
		_set_status(str(message.get("message", "")))


func _on_consumed(_response: Dictionary) -> void:
	pass


func _set_status(text: String) -> void:
	status = text
	status_changed.emit(text)
