extends BaseScreen
## Shop: coin packs (Google Play, Android app), and tokens, board themes and dice designs bought with coins.
##
## Signed in, the server keeps designs and bought coins with the account; a design
## is paid with earned coins first, then bought coins. As a guest, designs are bought
## on this device with earned coins, and coin packs need an account.
## Coins are only for things inside the game: they cannot be paid out, sent to other
## players or swapped for anything outside it.

const KINDS := {"token": "TOKENS", "board": "BOARD THEMES", "dice": "DICE DESIGNS"}

var _earned_label: Label
var _bought_label: Label
var _packs_box: VBoxContainer
var _status: Label
var _grids: Dictionary = {}
## Screenshots only: example Google Play prices (product_id -> price), shown as on Android.
var preview_prices: Dictionary = {}
## Design waiting for the server's answer ("kind:id"), so it is not bought twice.
var _pending := ""


func build() -> void:
	add_header("Shop")
	var balance := UIKit.card(Color("3a2a63"), 22, 16)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.add_child(UIKit.coin_icon(44))
	var amounts := VBoxContainer.new()
	amounts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_earned_label = UIKit.title("", 28, Color("ffe17a"))
	amounts.add_child(_earned_label)
	_bought_label = UIKit.label("", 15, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_LEFT, true)
	amounts.add_child(_bought_label)
	row.add_child(amounts)
	balance.add_child(row)
	content.add_child(balance)

	_status = UIKit.label("", 15, Palette.ACCENT, HORIZONTAL_ALIGNMENT_CENTER, true)
	content.add_child(_status)

	content.add_child(UIKit.section_label("COIN PACKS"))
	_packs_box = VBoxContainer.new()
	_packs_box.add_theme_constant_override("separation", 8)
	content.add_child(_packs_box)

	for kind in KINDS:
		content.add_child(UIKit.section_label(KINDS[kind]))
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 10)
		grid.add_theme_constant_override("v_separation", 10)
		content.add_child(grid)
		_grids[kind] = grid

	content.add_child(UIKit.label("You also get free coins every day from the daily bonus, matches, achievements and weekly events. Coins are for designs inside RsLUDO only. They cannot be cashed out, sent to other players or exchanged for anything outside the game.", 14, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))

	AppState.wallet_changed.connect(_refresh)
	OnlineService.message_received.connect(_on_message)
	OnlineService.account_changed.connect(func(_account: Dictionary) -> void: _refresh())
	PlayBilling.products_changed.connect(_refresh)
	PlayBilling.status_changed.connect(_on_billing_status)
	if OnlineService.is_signed_in():
		if OnlineService.is_connected_to_server():
			OnlineService.request_wallet()
		else:
			OnlineService.ensure_connected()
	_refresh()


func _refresh() -> void:
	_earned_label.text = "%d coins" % AppState.total_coins()
	if OnlineService.is_signed_in():
		_bought_label.text = "%d earned by playing  •  %d bought" % [AppState.coins, AppState.bought_coins]
	else:
		_bought_label.text = "Earned by playing. Sign in to buy coin packs and keep your designs with your account."
	_build_packs()
	for kind in KINDS:
		_build_designs(kind)
	if is_node_ready():
		_apply_visual_density(_packs_box)
		for kind in _grids:
			_apply_visual_density(_grids[kind])


## Why coin packs cannot be bought right now, or "" when they can.
func packs_blocked_reason() -> String:
	if not preview_prices.is_empty():
		return ""
	if not PlayBilling.is_supported():
		return "Coin packs are sold in the RsLUDO Android app from Google Play."
	if not OnlineService.is_signed_in():
		return "Sign in to buy coin packs, so the coins are kept with your account."
	if OnlineService.wallet_ready and not OnlineService.purchases_enabled:
		return "Coin packs are not on sale yet. Check back soon."
	if not PlayBilling.is_ready():
		return "Connecting to Google Play…"
	return ""


func _build_packs() -> void:
	_clear(_packs_box)
	var blocked := packs_blocked_reason()
	if not blocked.is_empty():
		var card := UIKit.card(Palette.PANEL, 18, 14)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 8)
		column.add_child(UIKit.label(blocked, 16, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
		if PlayBilling.is_supported() and not OnlineService.is_signed_in():
			var sign_in := UIKit.button("SIGN IN", UIKit.ButtonKind.PRIMARY, 54)
			sign_in.pressed.connect(SceneRouter.goto.bind("account"))
			column.add_child(sign_in)
		card.add_child(column)
		_packs_box.add_child(card)
		return
	for pack in Rewards.COIN_PACKS:
		var price := str(preview_prices.get(pack.product_id, "")) if not preview_prices.is_empty() else PlayBilling.price_of(str(pack.product_id))
		if price.is_empty():
			continue
		var card := UIKit.card(Palette.PANEL, 18, 12)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.add_child(UIKit.coin_icon(36))
		var texts := VBoxContainer.new()
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.add_child(UIKit.title("%d coins" % int(pack.coins), 20, Color("ffe17a")))
		texts.add_child(UIKit.label(str(pack.title), 14, Palette.TEXT_MUTED))
		row.add_child(texts)
		var buy := UIKit.button(price, UIKit.ButtonKind.PRIMARY, 52)
		buy.custom_minimum_size.x = 120
		buy.pressed.connect(_buy_pack.bind(str(pack.product_id)))
		row.add_child(buy)
		card.add_child(row)
		_packs_box.add_child(card)
	if _packs_box.get_child_count() == 0:
		_packs_box.add_child(UIKit.label("Coin packs are not on sale yet. Check back soon.", 16, Palette.TEXT_MUTED, HORIZONTAL_ALIGNMENT_CENTER, true))


func _build_designs(kind: String) -> void:
	var grid: GridContainer = _grids[kind]
	_clear(grid)
	for entry in (Rewards.TOKENS if kind == "token" else Rewards.BOARD_THEMES if kind == "board" else Rewards.DICE_STYLES):
		var design_id := str(entry.id)
		var owned := AppState.owns_design(kind, design_id)
		var using := AppState.equipped_design(kind) == design_id
		var button := Button.new()
		button.name = "%s_%s" % [kind, design_id]
		button.custom_minimum_size = Vector2(0, 132 if kind == "token" else 176 if kind == "board" else 112)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.focus_mode = Control.FOCUS_NONE
		var tile_style := UIKit.glass_style(20, 8)
		if using:
			tile_style.border_color = Palette.GOLD_TOP
			tile_style.border_width = 3.0
			tile_style.shadow_color = Color(Palette.GOLD_BOTTOM, 0.35)
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			button.add_theme_stylebox_override(state, tile_style)
		button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		var stack := VBoxContainer.new()
		stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		stack.alignment = BoxContainer.ALIGNMENT_CENTER
		var holder := CenterContainer.new()
		if kind == "board":
			holder.add_child(BoardSwatch.new(design_id))
		elif kind == "token":
			var pawn := PawnPreview.new(AppState.avatar_seat, design_id)
			pawn.custom_minimum_size = Vector2(60, 66)
			holder.add_child(pawn)
		else:
			var face := DiceFace.new()
			face.custom_minimum_size = Vector2(44, 44)
			face.value = 5
			face.face_color = Color(str(entry.body))
			face.pip_color = Color(str(entry.pip))
			holder.add_child(face)
		stack.add_child(holder)
		stack.add_child(UIKit.title(str(entry.title), 15, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
		var price := "IN USE" if using else ("USE" if owned else "%d coins" % int(entry.price))
		stack.add_child(UIKit.label(price, 13, Color("ffe17a") if not owned else Color("d8eaff"), HORIZONTAL_ALIGNMENT_CENTER))
		button.add_child(stack)
		UIKit.ignore_mouse_recursive(stack)
		button.pressed.connect(choose_design.bind(kind, design_id))
		grid.add_child(button)


## Puts on an owned design, or buys it. Signed in, the server does both, so the
## design stays with the account and bought coins can pay for it.
func choose_design(kind: String, design_id: String) -> void:
	var entry := Rewards.design(kind, design_id)
	if entry.is_empty() or not _pending.is_empty():
		return
	var owned := AppState.owns_design(kind, design_id)
	if OnlineService.is_signed_in() and OnlineService.wallet_ready and OnlineService.is_connected_to_server():
		if not owned and AppState.total_coins() < int(entry.price):
			_need_more(entry)
			return
		_pending = kind + ":" + design_id
		if owned:
			OnlineService.shop_equip(kind, design_id)
		else:
			OnlineService.shop_buy(kind, design_id)
		return
	if not owned and AppState.coins < int(entry.price):
		_need_more(entry)
		return
	AppState.buy_design_on_device(kind, design_id)
	show_toast(("Now using %s." if owned else "Bought %s!") % entry.title)
	_refresh()


func _need_more(entry: Dictionary) -> void:
	show_toast("You need %d more coins for %s." % [int(entry.price) - AppState.total_coins(), entry.title])


func _buy_pack(product_id: String) -> void:
	PlayBilling.buy(product_id)


func _on_message(message: Dictionary) -> void:
	var kind := str(message.get("type", ""))
	if kind not in ["SHOP_BOUGHT", "WALLET", "COIN_PURCHASE_DONE", "ERROR"]:
		return
	if kind == "SHOP_BOUGHT":
		_pending = ""
		AudioManager.play_win()
		show_toast("Bought %s!" % Rewards.design(str(message.get("kind", "")), str(message.get("design_id", ""))).get("title", "it"))
	elif kind == "WALLET" and not _pending.is_empty():
		_pending = ""
	elif kind == "COIN_PURCHASE_DONE" and int(message.get("coins", 0)) > 0:
		AudioManager.play_win()
	elif kind == "ERROR" and str(message.get("request", "")) in ["SHOP_BUY", "SHOP_EQUIP"]:
		_pending = ""
		show_toast(str(message.get("message", "That did not work. Please try again.")))
	_refresh()


func _on_billing_status(text: String) -> void:
	_status.text = text
	_refresh()


func _clear(box: Node) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


func handle_back() -> void:
	SceneRouter.goto("home")
