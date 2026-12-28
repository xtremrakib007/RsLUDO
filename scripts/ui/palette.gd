class_name Palette
extends RefCounted
## All colours in one place so the look can be re-skinned later.

const BG_TOP := Color("1a2763")
const BG_MID := Color("101a45")
const BG_BOTTOM := Color("060a1c")
## Soft light behind the top of every screen, and a cooler one lower down.
const BG_GLOW := Color("6d5cff")
const BG_GLOW_WARM := Color("ffb547")
const PANEL := Color("182544")
const PANEL_STRONG := Color("24365c")
const PANEL_BORDER := Color("34476d")
const OVERLAY := Color(0.02, 0.03, 0.08, 0.78)
const TEXT := Color("f5f7ff")
const TEXT_MUTED := Color("b8c5df")
const TEXT_DARK := Color("1d2240")
const ACCENT := Color("f8c44f")
## Premium gold used for main buttons and highlights (top, bottom and raised edge).
const GOLD_TOP := Color("ffe387")
const GOLD_BOTTOM := Color("f5a823")
const GOLD_LIP := Color("b46a0c")
const GOLD_SOFT := Color("f7d58a")
## Frosted panels: gradient face and a faint light edge.
const GLASS_TOP := Color(0.17, 0.24, 0.47, 0.88)
const GLASS_BOTTOM := Color(0.09, 0.13, 0.30, 0.90)
const GLASS_BORDER := Color(0.66, 0.76, 1.0, 0.20)
## Secondary buttons.
const BUTTON_TOP := Color("3b5bb0")
const BUTTON_BOTTOM := Color("24397a")
const BUTTON_LIP := Color("121c3e")
## Text fields sit sunk into panels.
const FIELD := Color(0.02, 0.05, 0.14, 0.55)
const CLASSIC_ACCENT := Color("4f6bff")
const SNAKE_ACCENT := Color("27a85a")
const SNAKE_BODY := Color("49c26b")
const SNAKE_BELLY := Color("c9f08a")

const BOARD_BG := Color("fdfaf2")
const BOARD_FRAME := Color("2a2f55")
const BOARD_LINE := Color("cfc8b3")
const STAR := Color("b9b19b")

const SEAT_COLORS := [Color("e8413c"), Color("2fb457"), Color("f6c026"), Color("2f7fe0"), Color("f57c1f"), Color("9a4fe0")]
const SEAT_NAMES := ["Red", "Green", "Yellow", "Blue", "Orange", "Purple"]
## Snake colours on the Snake Ludo board (cartoon, friendly).
const SNAKE_COLORS := [Color("3dbb6b"), Color("8e5bd6"), Color("f08a24"), Color("1aa3a3")]
## Placeholder character skin tones, one per seat, for visual variety.
const SKIN_TONES := [Color("f2c7a5"), Color("8d5a3b"), Color("e0ac69"), Color("c68642"), Color("a9683f"), Color("ffdbc0")]


static func seat_color(seat: int) -> Color:
	return SEAT_COLORS[seat]


static func seat_name(seat: int) -> String:
	return SEAT_NAMES[seat]


static func snake_color(index: int) -> Color:
	return SNAKE_COLORS[posmod(index, SNAKE_COLORS.size())]


static func skin_tone(seat: int) -> Color:
	return SKIN_TONES[seat]


## Seat colour faded towards grey, for seats nobody plays in.
static func inactive_seat_color(seat: int, faded_to: Color = Color("d9d6cc")) -> Color:
	return seat_color(seat).lerp(faded_to, 0.72)
