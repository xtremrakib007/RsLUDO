class_name ShareWinPopup
extends PopupCard
## Shows the picture of your win before it is shared.

## A short message for the screen behind.
signal said(text: String)

var _config: MatchConfig
var _ranking: Array[int]
var _owner_clear: bool
var _picture: TextureRect
var _share: Button
var _png := PackedByteArray()


func _init(config: MatchConfig, ranking: Array[int], owner_clear: bool) -> void:
	super()
	name = "ShareWinPopup"
	# Above the confetti and fireworks of the result screen.
	z_index = 40
	_config = config
	_ranking = ranking
	_owner_clear = owner_clear
	box.add_child(UIKit.title("Share your win", 32, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	_picture = TextureRect.new()
	_picture.name = "Picture"
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(_picture)
	_share = add_button("SHARE", UIKit.ButtonKind.PRIMARY, _send)
	_share.name = "ShareNow"
	_share.disabled = true
	add_button("CLOSE", UIKit.ButtonKind.GHOST, close)


func _ready() -> void:
	super()
	_picture.custom_minimum_size.y = clampf(get_viewport_rect().size.y * 0.5, 260.0, 640.0)
	var image: Image = await WinCard.render(self, _config, _ranking, _owner_clear)
	if image != null and is_inside_tree():
		show_picture(image)


func show_picture(image: Image) -> void:
	_png = image.save_png_to_buffer()
	_picture.texture = ImageTexture.create_from_image(image)
	_share.disabled = false


func _send() -> void:
	match PictureShare.share(_png, WinCard.message(_config, _ranking, _owner_clear, InviteLink.base_url())):
		"sheet", "text":
			close()
		"saved":
			said.emit("Picture saved. The message is copied too.")
			close()
		_:
			said.emit("The picture could not be shared.")
