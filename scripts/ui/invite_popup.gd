class_name InvitePopup
extends PopupCard
## "Ann invited you to play", shown on any screen outside a match. JOIN opens the
## Online screen and joins the room. Closing it keeps the invite on the Online screen.


static func open(host: Node) -> InvitePopup:
	var popup := InvitePopup.new()
	popup.name = "InvitePopup"
	host.add_child(popup)
	popup._fill()
	return popup


## "Ann invited you to a 2-player game."
static func text_for(invite: Dictionary) -> String:
	var who := str(invite.get("from_name", "A player"))
	if bool(invite.get("party", false)):
		return "%s wants you as their Team Up partner (2 vs 2 against random players)." % who
	return "%s invited you to a %d-player game." % [who, int(invite.get("player_count", 2))]


func _fill() -> void:
	box.add_child(UIKit.title("Game invite", 28, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	box.add_child(UIKit.label(text_for(OnlineService.pending_invite), 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	add_button("JOIN", UIKit.ButtonKind.PRIMARY, func() -> void:
		AppState.pending_online_action = {"kind": "join", "code": str(OnlineService.pending_invite.get("room_code", ""))}
		OnlineService.pending_invite = {}
		close()
		SceneRouter.goto("online"))
	add_button("NO THANKS", UIKit.ButtonKind.SECONDARY, func() -> void:
		OnlineService.decline_invite()
		close())
