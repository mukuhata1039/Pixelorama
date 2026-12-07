extends Button

enum MenuOptions { PROPERTIES, PLAY_AUDIO, SELECT_PIXELS, CENTER, DELETE, LINK, UNLINK, CLONE_CEL, COPY_SAME_MARKER }

## A 5px hit target remains usable even in the 20px compact timeline.
const CEL_DRAG_BORDER := 5.0
## The active frame/layer guides are separate from the selected cel range.
const ACTIVE_GUIDE_COLOR := Color("688ea4")
const RANGE_OUTLINE_COLOR := Color("d1c275")

const MARKER_COLORS := [
	Color("e9a83b"), Color("4fa6d8"), Color("64b989"), Color("be83d8"),
	Color("e07980"), Color("d5c153"), Color("d88f59"), Color("9296a5")
]
var _marker_color_menu: PopupMenu

var frame := 0
var layer := 0
var cel: BaseCel

var _drag_started_on_selected_border := false
## A Shift-range drag extends the original selection, not the preview from
## the previous mouse position. Snapshot it when the mouse button goes down.
var _range_drag_additive := false
var _range_drag_base_cels: Array = []

@onready var popup_menu: PopupMenu = $PopupMenu
@onready var ui_color_rect: ColorRect = $UIColorRect
@onready var linked_rect: ColorRect = $Linked
@onready var cel_texture: TextureRect = $CelTexture
@onready var transparent_checker: ColorRect = $CelTexture/TransparentChecker
@onready var z_index_indicator: TextureRect = $ZIndexIndicator
@onready var properties: AcceptDialog = Global.control.find_child("CelProperties")


func _ready() -> void:
	if DisplayServer.is_touchscreen_available():
		mouse_filter = Control.MOUSE_FILTER_PASS
	Themes.theme_switched.connect(cel_switched.bind(true))
	cel = Global.current_project.frames[frame].cels[layer]
	button_setup()
	apply_compact_layout(Global.animation_timeline.compact_timeline)
	_dim_checker()
	cel.texture_changed.connect(_dim_checker)
	z_index_indicator.visible = cel.z_index != 0
	# Draw a readable color strip above the thumbnail, inside the selection border.
	move_child(ui_color_rect, cel_texture.get_index())
	ui_color_rect.anchor_bottom = 0.0
	ui_color_rect.offset_left = 2
	ui_color_rect.offset_top = 2
	ui_color_rect.offset_right = -2
	ui_color_rect.offset_bottom = 6
	_refresh_cel_color()
	cel.z_index_changed.connect(func(): z_index_indicator.visible = cel.z_index != 0)
	cel.ui_color_changed.connect(_refresh_cel_color)
	for selected in Global.current_project.selected_cels:
		if selected[1] == layer and selected[0] == frame:
			button_pressed = true
	cel_switched()
	popup_menu.add_item("Properties", MenuOptions.PROPERTIES)
	if cel is AudioCel:
		popup_menu.add_item("Play audio here", MenuOptions.PLAY_AUDIO)
		_is_playing_audio()
		Global.cel_switched.connect(_is_playing_audio)
		Themes.theme_switched.connect(_is_playing_audio)
		Global.current_project.fps_changed.connect(_is_playing_audio)
		Global.current_project.layers[layer].audio_changed.connect(_is_playing_audio)
		Global.current_project.layers[layer].playback_frame_changed.connect(_is_playing_audio)
	else:
		popup_menu.add_item("Select pixels", MenuOptions.SELECT_PIXELS)
	if cel is PixelCel:
		popup_menu.add_item("Center content", MenuOptions.CENTER)
		popup_menu.add_item("Delete", MenuOptions.DELETE)
		popup_menu.add_item("Link cels to", MenuOptions.LINK)
		popup_menu.add_item("Unlink cels", MenuOptions.UNLINK)
		_set_menu_shortcut(&"clone_cel", popup_menu, "Clone Cel", MenuOptions.CLONE_CEL, true)
		popup_menu.add_item("同じ色のセルに全コピー", MenuOptions.COPY_SAME_MARKER)
	elif cel is GroupCel:
		transparent_checker.visible = false


## Shrink only the timeline thumbnail and badges; keep the cel's contents intact.
func apply_compact_layout(enabled: bool) -> void:
	var padding := 2.0 if enabled else 6.0
	cel_texture.offset_left = padding
	cel_texture.offset_top = padding
	cel_texture.offset_right = -padding
	cel_texture.offset_bottom = -padding
	var linked_half_height := 6.0 if enabled else 8.0
	linked_rect.custom_minimum_size.y = linked_half_height * 2
	linked_rect.offset_top = -linked_half_height
	linked_rect.offset_bottom = linked_half_height
	z_index_indicator.offset_left = -12.0 if enabled else -18.0
	z_index_indicator.offset_top = -12.0 if enabled else -18.0
	z_index_indicator.offset_right = -2.0 if enabled else -3.0
	z_index_indicator.offset_bottom = -2.0 if enabled else -3.0


func _unhandled_input(event: InputEvent) -> void:
	if event.is_pressed() and [frame, layer] in Global.current_project.selected_cels:
		popup_menu.activate_item_by_event(event)


func _set_menu_shortcut(
	action: StringName,
	menu: PopupMenu,
	label: String,
	id: int,
	echo := false,
) -> void:
	var menu_shortcut := Shortcut.new()
	var event := InputEventAction.new()
	event.action = action
	menu_shortcut.events.append(event)
	menu.add_shortcut(menu_shortcut, id, false, echo)
	menu.set_item_text(menu.get_item_index(id), label)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		tooltip_text = (
			tr("Frame: %s, Layer: %s") % [frame + 1, Global.current_project.layers[layer].name]
		)


## Aseprite separates the timeline selection range from the blue row/column
## guides. Every row/column touched by the selected cells receives a blue guide,
## but the active editing cel remains independent of the range selection.
## Only the selected cells receive the dark fill and thin yellow perimeter.
func cel_switched(_force_stylebox_change := false) -> void:
	var project := Global.current_project
	z_index = 1 if button_pressed else 0
	var on_guide_frame: bool = Global.animation_timeline.range_guide_frames.has(frame)
	var on_guide_layer: bool = Global.animation_timeline.range_guide_layers.has(layer)
	var in_active_guides: bool = on_guide_frame or on_guide_layer
	for style_name: StringName in [&"normal", &"hover"]:
		remove_theme_stylebox_override(style_name)
		if in_active_guides:
			var source := Global.control.theme.get_stylebox(style_name, &"CelButton")
			if source is StyleBoxFlat:
				var guide := source.duplicate() as StyleBoxFlat
				var guide_strength := 0.7 if on_guide_frame and on_guide_layer else 0.55
				guide.bg_color = guide.bg_color.lerp(ACTIVE_GUIDE_COLOR, guide_strength)
				add_theme_stylebox_override(style_name, guide)
	_update_range_outline()
	queue_redraw()


## Every selected cel must keep the 1px internal grid. Previously the
## pressed StyleBox hid the borders between selected neighbors, which merged
## the entire range into one solid dark rectangle. The thin yellow range outline
## is drawn separately in _draw() so it doesn't replace the internal grid.
func _update_range_outline() -> void:
	var project := Global.current_project
	# Preview membership is hashed so every mouse move does not scan the
	# entire rectangular selection separately for every cel button.
	var inside_selection: bool
	if Global.animation_timeline.drag_range_preview_active:
		inside_selection = Global.animation_timeline.drag_range_preview_lookup.has(
			Vector2i(frame, layer)
		)
	else:
		inside_selection = project.selected_cels.has([frame, layer])
	if not inside_selection:
		remove_theme_stylebox_override(&"pressed")
		remove_theme_stylebox_override(&"hover_pressed")
		return
	var source := Global.control.theme.get_stylebox(&"pressed", &"CelButton")
	var normal_source := Global.control.theme.get_stylebox(&"normal", &"CelButton")
	if not source is StyleBoxFlat or not normal_source is StyleBoxFlat:
		return
	var normal := normal_source as StyleBoxFlat
	var style := source.duplicate() as StyleBoxFlat
	# Retain a distinct, readable cell for every frame, even inside a
	# rectangular selection. Leave room for textures and linked-cel badges.
	style.bg_color = normal.bg_color.lerp(ACTIVE_GUIDE_COLOR, 0.30)
	var focus_frame: int = project.current_frame
	var focus_layer: int = project.current_layer
	if Global.animation_timeline.drag_range_preview_active:
		focus_frame = Global.animation_timeline.drag_range_preview_target.x
		focus_layer = Global.animation_timeline.drag_range_preview_target.y
	if frame == focus_frame and layer == focus_layer:
		style.bg_color = normal.bg_color.lerp(ACTIVE_GUIDE_COLOR, 0.65)
	style.border_color = normal.border_color
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	add_theme_stylebox_override(&"pressed", style)
	add_theme_stylebox_override(&"hover_pressed", style)


## Render only the perimeter of the actual selected range. The base Button
## still draws all dark internal grid borders and the original cel thumbnail.
## Borders touching a selected neighbor are not part of the yellow perimeter.
func _draw() -> void:
	if not is_instance_valid(Global.current_project):
		return
	# While the rectangle is being dragged, only its moving outline is
	# visible. Do not leave the old committed range's border underneath it.
	if Global.animation_timeline.selection_drag_highlight.visible:
		return
	var timeline := Global.animation_timeline
	var selected: Array = timeline.get_displayed_selected_cels()
	if not selected.has([frame, layer]):
		return
	var x_end := size.x - 0.5
	var y_end := size.y - 0.5
	if frame > 0 and not selected.has([frame - 1, layer]):
		draw_line(Vector2(0.5, 0.5), Vector2(0.5, y_end), RANGE_OUTLINE_COLOR, 1.0, false)
	elif frame == 0 and (
		timeline.drag_range_preview_active or not timeline.is_layer_header_range(layer)
	):
		draw_line(Vector2(0.5, 0.5), Vector2(0.5, y_end), RANGE_OUTLINE_COLOR, 1.0, false)
	if not selected.has([frame + 1, layer]):
		draw_line(Vector2(x_end, 0.5), Vector2(x_end, y_end), RANGE_OUTLINE_COLOR, 1.0, false)
	if layer < Global.current_project.layers.size() - 1:
		if not selected.has([frame, layer + 1]):
			draw_line(Vector2(0.5, 0.5), Vector2(x_end, 0.5), RANGE_OUTLINE_COLOR, 1.0, false)
	elif timeline.drag_range_preview_active or not timeline.is_frame_header_range(frame):
		draw_line(Vector2(0.5, 0.5), Vector2(x_end, 0.5), RANGE_OUTLINE_COLOR, 1.0, false)
	if not selected.has([frame, layer - 1]):
		draw_line(Vector2(0.5, y_end), Vector2(x_end, y_end), RANGE_OUTLINE_COLOR, 1.0, false)

func button_setup() -> void:
	custom_minimum_size.x = Global.animation_timeline.cel_size
	custom_minimum_size.y = Global.animation_timeline.cel_size

	var base_layer := Global.current_project.layers[layer]
	tooltip_text = tr("Frame: %s, Layer: %s") % [frame + 1, base_layer.name]
	if cel is not AudioCel:
		cel_texture.texture = cel.image_texture
	if is_instance_valid(linked_rect):
		linked_rect.visible = cel.link_set != null
		if cel.link_set != null:
			linked_rect.color.h = cel.link_set["hue"]


## Remember where the press began: Godot starts drag-and-drop after the mouse moves,
## when the pointer may no longer be on the original 5px border.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_range_drag_additive = (
				Input.is_action_pressed(&"shift")
				and not Global.is_ctrl_or_cmd_pressed()
				and not Input.is_key_pressed(KEY_ALT)
			)
			_range_drag_base_cels = (
				Global.current_project.selected_cels.duplicate(true) if _range_drag_additive else []
			)
			_drag_started_on_selected_border = (
				not _range_drag_additive
				and Global.current_project.selected_cels.has([frame, layer])
				and (
					_is_drag_border(event.position)
					or Global.is_ctrl_or_cmd_pressed()
					or Input.is_key_pressed(KEY_ALT)
				)
			)
			# Aseprite's handleRangeMouseDown highlights the first cel and
			# its row/column immediately on mouse press, before the drag
			# threshold is reached. Only the visual range changes here:
			# actual selected_cels will still be committed by the click
			# callback or the rectangle's drop handler.
			if (
				not _drag_started_on_selected_border
				and not DisplayServer.is_touchscreen_available()
				and not Global.is_ctrl_or_cmd_pressed()
				and not Input.is_key_pressed(KEY_ALT)
			):
				Global.animation_timeline.update_drag_cel_range_preview(
					[frame, layer], frame, layer, _range_drag_additive, _range_drag_base_cels
				)
		elif event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			# A simple click never starts a Godot drag. Discard its temporary
			# display before the Button's released/pressed callback commits
			# the actual active cel and selection.
			if (
				not get_viewport().gui_is_dragging()
				and not Global.animation_timeline.selection_drag_highlight.visible
			):
				Global.animation_timeline.clear_drag_cel_range_preview()
	elif event is InputEventMouseMotion:
		var shift_range_selection := (
			Input.is_action_pressed(&"shift")
			and not Global.is_ctrl_or_cmd_pressed()
			and not Input.is_key_pressed(KEY_ALT)
		)
		var moving_selected_cels := (
			not shift_range_selection
			and Global.current_project.selected_cels.has([frame, layer])
			and (
				_is_drag_border(event.position)
				or Global.is_ctrl_or_cmd_pressed()
				or Input.is_key_pressed(KEY_ALT)
			)
		)
		var copying_selected_cels := (
			not shift_range_selection
			and Global.current_project.selected_cels.has([frame, layer])
			and (Global.is_ctrl_or_cmd_pressed() or Input.is_key_pressed(KEY_ALT))
		)
		mouse_default_cursor_shape = (
			Control.CURSOR_CAN_DROP
			if copying_selected_cels
			else Control.CURSOR_MOVE if moving_selected_cels else Control.CURSOR_ARROW
		)


func _is_drag_border(local_pos: Vector2) -> bool:
	# Aseprite uses the outside of the selected range, not every inner cell edge.
	var selected: Array = Global.current_project.selected_cels
	if not selected.has([frame, layer]):
		return false
	return (
		(local_pos.x < CEL_DRAG_BORDER and not selected.has([frame - 1, layer]))
		or (local_pos.x >= size.x - CEL_DRAG_BORDER and not selected.has([frame + 1, layer]))
		or (local_pos.y < CEL_DRAG_BORDER and not selected.has([frame, layer + 1]))
		or (local_pos.y >= size.y - CEL_DRAG_BORDER and not selected.has([frame, layer - 1]))
	)


func _on_CelButton_pressed() -> void:
	var project := Global.current_project
	var is_left_click := Input.is_action_just_released(&"left_mouse")
	if is_left_click or Input.is_action_just_released(&"ui_accept"):
		Global.transform_content_confirmed.emit()
		var frame_layer := [frame, layer]
		if is_left_click and Global.is_ctrl_or_cmd_pressed() and Input.is_action_pressed("shift"):
			# On the timeline, Ctrl+Shift+click adds the clicked cel's pixels to
			# the canvas selection. Do not add timeline cels or change the active cel.
			if cel is not AudioCel:
				# A separate method keeps the existing two-argument select_cel_pixels()
				# signature intact. Resolve dynamically so stale Godot class metadata
				# cannot reject this call while the editor reloads scripts.
				Global.canvas.selection.call(
					"add_cel_pixels_to_selection", project.layers[layer], project.frames[frame]
				)
			# Button presses are toggled by Godot before this callback. Restore
			# the appearance of the existing timeline cel selection.
			button_pressed = project.selected_cels.has(frame_layer)
			cel_switched()
			return
		if is_left_click and Global.is_ctrl_or_cmd_pressed() and cel is not AudioCel:
			# Take opaque pixels from this cel as a canvas selection only.
			# Do not change the editing frame/layer or the timeline cel selection.
			Global.canvas.selection.select_cel_pixels(project.layers[layer], project.frames[frame])
			button_pressed = project.selected_cels.has(frame_layer)
			cel_switched()
			return
		Global.animation_timeline.select_cel_range_source()
		var change_cel := true
		if Input.is_action_pressed("shift"):
			# Add/remove individual, possibly non-adjacent cels.
			if project.selected_cels.has(frame_layer):
				if project.selected_cels.size() > 1:
					project.selected_cels.erase(frame_layer)
					change_cel = false
			else:
				project.selected_cels.append(frame_layer)
		else:
			project.selected_cels = [frame_layer]

		if change_cel:
			project.change_cel(frame, layer)
		else:
			var remaining_cel: Array = project.selected_cels[0]
			project.change_cel(remaining_cel[0], remaining_cel[1])
			release_focus()

	elif Input.is_action_just_released("right_mouse"):
		_ensure_marker_color_menu()
		_update_marker_menu_checks()
		var marker_item := popup_menu.get_item_index(MenuOptions.COPY_SAME_MARKER)
		if marker_item >= 0:
			popup_menu.set_item_disabled(marker_item, _same_marker_plan()["copies"].is_empty())
		popup_menu.popup_on_parent(Rect2(get_global_mouse_position(), Vector2.ONE))
		button_pressed = !button_pressed
	elif Input.is_action_just_released("middle_mouse"):
		button_pressed = !button_pressed
		_delete_cel_content()
	else:  # An example of this would be Space
		button_pressed = !button_pressed

func _on_PopupMenu_id_pressed(id: int) -> void:
	var project := Global.current_project
	var layer_class := project.layers[layer]
	match id:
		MenuOptions.PROPERTIES:
			properties.cel_indices = _get_cel_indices()
			properties.popup_centered_clamped()
		MenuOptions.PLAY_AUDIO:
			if layer_class is AudioLayer:
				layer_class.playback_frame = frame
		MenuOptions.SELECT_PIXELS:
			Global.canvas.selection.select_cel_pixels(layer_class, project.frames[frame])
		MenuOptions.CENTER:
			DrawingAlgos.center_cels(_get_cel_indices())
		MenuOptions.DELETE:
			_delete_cel_content()

		MenuOptions.LINK, MenuOptions.UNLINK:
			if id == MenuOptions.UNLINK:
				project.undo_redo.create_action("Unlink Cel")
				var selected_cels := _get_cel_indices(true)
				if not selected_cels.has([frame, layer]):
					selected_cels.append([frame, layer])  # Include this cel with the selected ones
				for cel_index in selected_cels:
					if layer != cel_index[1]:  # Skip selected cels not on the same layer
						continue
					var s_cel := project.frames[cel_index[0]].cels[cel_index[1]]
					if s_cel.link_set == null:  # Skip cels that aren't linked
						continue
					project.undo_redo.add_do_method(
						project.layers[layer].link_cel.bind(s_cel, null)
					)
					project.undo_redo.add_undo_method(
						project.layers[layer].link_cel.bind(s_cel, s_cel.link_set)
					)
					if s_cel.link_set.size() > 1:  # Skip copying content if not linked to another
						var new_texture := ImageTexture.create_from_image(s_cel.get_image())
						project.undo_redo.add_do_method(
							s_cel.set_content.bind(s_cel.copy_content(), new_texture)
						)
						project.undo_redo.add_undo_method(
							s_cel.set_content.bind(s_cel.get_content(), s_cel.image_texture)
						)

			elif id == MenuOptions.LINK:
				project.undo_redo.create_action("Link Cel")
				var link_set: Dictionary = {} if cel.link_set == null else cel.link_set
				if cel.link_set == null:
					project.undo_redo.add_do_method(
						project.layers[layer].link_cel.bind(cel, link_set)
					)
					project.undo_redo.add_undo_method(
						project.layers[layer].link_cel.bind(cel, null)
					)

				for cel_index in project.selected_cels:
					if layer != cel_index[1]:  # Skip selected cels not on the same layer
						continue
					var s_cel := project.frames[cel_index[0]].cels[cel_index[1]]
					if cel == s_cel:  # Don't need to link cel to itself
						continue
					if s_cel.link_set == link_set:  # Skip cels that were already linked
						continue
					project.undo_redo.add_do_method(
						project.layers[layer].link_cel.bind(s_cel, link_set)
					)
					project.undo_redo.add_undo_method(
						project.layers[layer].link_cel.bind(s_cel, s_cel.link_set)
					)
					project.undo_redo.add_do_method(
						s_cel.set_content.bind(cel.get_content(), cel.image_texture)
					)
					project.undo_redo.add_undo_method(
						s_cel.set_content.bind(s_cel.get_content(), s_cel.image_texture)
					)

			# Remove and add a new cel button to update appearance (can't use button_setup
			# because there is no guarantee that it will be the exact same cel button instance)
			# May be able to use button_setup with a lambda to find correct cel button in Godot 4
			for f in project.frames.size():
				project.undo_redo.add_do_method(
					Global.animation_timeline.project_cel_removed.bind(f, layer)
				)
				project.undo_redo.add_undo_method(
					Global.animation_timeline.project_cel_removed.bind(f, layer)
				)
				project.undo_redo.add_do_method(
					Global.animation_timeline.project_cel_added.bind(f, layer)
				)
				project.undo_redo.add_undo_method(
					Global.animation_timeline.project_cel_added.bind(f, layer)
				)

			project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
			project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
			project.undo_redo.commit_action()

		MenuOptions.CLONE_CEL:
			_clone_cel_content(_get_cel_indices())
		MenuOptions.COPY_SAME_MARKER:
			_copy_same_marker()


## One source per RGB marker and layer. The right-clicked cel wins its own group.
## Other ambiguous groups are rejected before changing any cel.
const PALETTE_PATH := "user://frame_marker_palette.cfg"
static var _palette: Array[Color] = []
static var _palette_loaded := false
const MARKER_CLEAR_ID := 1000000
const MARKER_CUSTOM_ID := 1000001
const MARKER_EDIT_ID := 1000002
const MARKER_SEQUENCE_ID := 1000003
const MARKER_COPY_ID := 1000004
const MARKER_PASTE_ID := 1000005
static var _marker_clipboard: Dictionary = {}


func _load_marker_palette() -> void:
	if _palette_loaded:
		return
	_palette_loaded = true
	var config := ConfigFile.new()
	config.load(PALETTE_PATH)
	var count := maxi(0, int(config.get_value("palette", "count", MARKER_COLORS.size())))
	for i in count:
		var fallback: Color = MARKER_COLORS[i % MARKER_COLORS.size()]
		var value: Variant = config.get_value("colors", str(i), fallback)
		_palette.append(value if value is Color else fallback)


func _ensure_marker_color_menu() -> void:
	_load_marker_palette()
	if not is_instance_valid(_marker_color_menu):
		_marker_color_menu = PopupMenu.new()
		_marker_color_menu.name = "MarkerColors"
		popup_menu.add_child(_marker_color_menu)
		popup_menu.add_separator()
		popup_menu.add_submenu_node_item("セルの色", _marker_color_menu)
		_marker_color_menu.id_pressed.connect(_on_marker_color_chosen)
	_marker_color_menu.clear()
	for i in _palette.size():
		var image := Image.create(12, 12, false, Image.FORMAT_RGBA8)
		image.fill(_palette[i])
		_marker_color_menu.add_icon_radio_check_item(
			ImageTexture.create_from_image(image), "%d: #%s" % [i + 1, _palette[i].to_html(false)], i
		)
	_marker_color_menu.add_separator()
	_marker_color_menu.add_radio_check_item("色を解除", MARKER_CLEAR_ID)
	_marker_color_menu.add_item("任意の色…", MARKER_CUSTOM_ID)
	_marker_color_menu.add_separator()
	_marker_color_menu.add_item("登録色を編集…", MARKER_EDIT_ID)
	if not _horizontal_marker_indices().is_empty() and not _palette.is_empty():
		_marker_color_menu.add_item("登録色を順番に割り当て", MARKER_SEQUENCE_ID)
	_marker_color_menu.add_separator()
	_marker_color_menu.add_item("色をコピー", MARKER_COPY_ID)
	_marker_color_menu.set_item_disabled(
		_marker_color_menu.get_item_index(MARKER_COPY_ID),
		expand_color_targets(Global.current_project, _get_cel_indices()).is_empty()
	)
	_marker_color_menu.add_item("色を貼り付け", MARKER_PASTE_ID)
	_marker_color_menu.set_item_disabled(
		_marker_color_menu.get_item_index(MARKER_PASTE_ID), _marker_clipboard.is_empty()
	)


## Expand group cells for color operations regardless of timeline collapse state.
static func expand_color_targets(project: Project, indices: Array) -> Array:
	var targets: Array = []
	var seen := {}
	for coord in indices:
		var f: int = coord[0]
		var l: int = coord[1]
		if f < 0 or f >= project.frames.size() or l < 0 or l >= project.layers.size():
			continue
		var base_layer := project.layers[l]
		var candidates: Array[BaseLayer] = [base_layer]
		if base_layer is GroupLayer:
			candidates = base_layer.get_children(true)
		for candidate in candidates:
			if candidate is GroupLayer:
				continue
			var key := Vector2i(f, candidate.index)
			if not seen.has(key):
				seen[key] = true
				targets.append([key.x, key.y])
	return targets


func _update_marker_menu_checks() -> void:
	var indices := expand_color_targets(Global.current_project, _get_cel_indices())
	var project := Global.current_project
	var current := Color.TRANSPARENT
	if not indices.is_empty():
		current = project.frames[indices[0][0]].cels[indices[0][1]].ui_color
	var mixed := indices.is_empty()
	for coord in indices:
		if project.frames[coord[0]].cels[coord[1]].ui_color.to_html() != current.to_html():
			mixed = true
			break
	for i in _palette.size():
		_marker_color_menu.set_item_checked(i, not mixed and current.a > 0 and current.to_html(false) == _palette[i].to_html(false))
	_marker_color_menu.set_item_checked(_marker_color_menu.get_item_index(MARKER_CLEAR_ID), not mixed and current.a == 0)


func _on_marker_color_chosen(id: int) -> void:
	var project := Global.current_project
	var indices := expand_color_targets(project, _get_cel_indices())
	if id == MARKER_COPY_ID:
		_copy_marker_colors(project, indices)
	elif id == MARKER_PASTE_ID:
		_paste_marker_colors(project)
	elif id == MARKER_SEQUENCE_ID:
		_apply_marker_sequence(project)
	elif id == MARKER_EDIT_ID:
		_edit_marker_palette()
	elif id == MARKER_CUSTOM_ID:
		var dialog := ConfirmationDialog.new()
		dialog.title = "セルの色"
		var picker := ColorPicker.new()
		picker.edit_alpha = false
		var current := Color.TRANSPARENT
		if not indices.is_empty():
			current = project.frames[indices[0][0]].cels[indices[0][1]].ui_color
		picker.color = current if current.a > 0 else Color.WHITE
		dialog.add_child(picker)
		Global.control.add_child(dialog)
		dialog.confirmed.connect(func():
			if Global.current_project == project:
				_apply_marker_color(project, indices, picker.color.to_html(false))
			dialog.queue_free()
		)
		dialog.canceled.connect(dialog.queue_free)
		dialog.popup_centered()
	elif id == MARKER_CLEAR_ID:
		_apply_marker_color(project, indices, "")
	elif id >= 0 and id < _palette.size():
		_apply_marker_color(project, indices, _palette[id].to_html(false))


## Timeline layers are displayed in descending index order.
func _marker_origin(indices: Array) -> Vector2i:
	var origin := Vector2i(indices[0][0], indices[0][1])
	for coord in indices:
		origin.x = mini(origin.x, coord[0])
		origin.y = maxi(origin.y, coord[1])
	return origin


func _copy_marker_colors(project: Project, indices: Array) -> void:
	if indices.is_empty():
		return
	var origin := _marker_origin(indices)
	_marker_clipboard.clear()
	for coord in indices:
		var offset := Vector2i(coord[0], coord[1]) - origin
		_marker_clipboard[offset] = project.frames[coord[0]].cels[coord[1]].ui_color


func _paste_marker_colors(project: Project) -> void:
	if _marker_clipboard.is_empty():
		return
	var selected := _get_cel_indices()
	if selected.is_empty():
		return
	var targets := expand_color_targets(project, selected)
	var origin := _marker_origin(targets if not targets.is_empty() else selected)
	var changes: Dictionary = {}
	if selected.size() == 1:
		# A single cell anchors the entire copied pattern.
		for offset: Vector2i in _marker_clipboard:
			var pos := origin + offset
			for coord in expand_color_targets(project, [[pos.x, pos.y]]):
				var target := project.frames[coord[0]].cels[coord[1]]
				if target.ui_color != _marker_clipboard[offset]:
					changes[target] = _marker_clipboard[offset]
	else:
		# A multi-cell selection limits the paste to matching selected positions.
		for coord in targets:
			var offset := Vector2i(coord[0], coord[1]) - origin
			if not _marker_clipboard.has(offset):
				continue
			var target := project.frames[coord[0]].cels[coord[1]]
			if target.ui_color != _marker_clipboard[offset]:
				changes[target] = _marker_clipboard[offset]
	if changes.is_empty():
		return
	project.undo_redo.create_action("Set Cel Color")
	for target in changes:
		project.undo_redo.add_do_property(target, "ui_color", changes[target])
		project.undo_redo.add_undo_property(target, "ui_color", target.ui_color)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, -1, -1, project))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, -1, -1, project))
	project.undo_redo.commit_action()


func _horizontal_marker_indices() -> Array:
	var indices := _get_cel_indices()
	if indices.size() < 2:
		return []
	var row: int = indices[0][1]
	for coord in indices:
		if coord[1] != row:
			return []
	indices.sort_custom(_sort_cel_indices_by_frame)
	return indices


func _apply_marker_sequence(project: Project) -> void:
	var indices := _horizontal_marker_indices()
	var changes: Dictionary = {}
	for i in mini(indices.size(), _palette.size()):
		var color := Color.html(_palette[i].to_html(false))
		for coord in expand_color_targets(project, [indices[i]]):
			var target := project.frames[coord[0]].cels[coord[1]]
			if target.ui_color != color:
				changes[target] = color
	if changes.is_empty():
		return
	project.undo_redo.create_action("Set Cel Color")
	for target in changes:
		project.undo_redo.add_do_property(target, "ui_color", changes[target])
		project.undo_redo.add_undo_property(target, "ui_color", target.ui_color)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, -1, -1, project))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, -1, -1, project))
	project.undo_redo.commit_action()


func _edit_marker_palette() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "登録色を編集"
	var layout := HBoxContainer.new()
	layout.add_theme_constant_override("separation", 16)
	var left := VBoxContainer.new()
	layout.add_child(left)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(240, 300)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	var controls := HBoxContainer.new()
	left.add_child(controls)
	var add := Button.new()
	add.text = "＋ 追加"
	controls.add_child(add)
	var remove := Button.new()
	remove.text = "－ 削除"
	controls.add_child(remove)
	var reset := Button.new()
	reset.text = "初期色に戻す"
	left.add_child(reset)
	var picker := ColorPicker.new()
	picker.edit_alpha = false
	layout.add_child(picker)
	var colors: Array[Color] = _palette.duplicate()
	var swatches: Array[ColorRect] = []
	var buttons: Array[Button] = []
	var active := [0 if not colors.is_empty() else -1]
	var rebuild := func():
		for child in list.get_children():
			list.remove_child(child)
			child.queue_free()
		swatches.clear()
		buttons.clear()
		var button_group := ButtonGroup.new()
		for i in colors.size():
			var row := HBoxContainer.new()
			list.add_child(row)
			var button := Button.new()
			button.toggle_mode = true
			button.button_group = button_group
			button.custom_minimum_size = Vector2(110, 30)
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.text = "%d: #%s" % [i + 1, colors[i].to_html(false)]
			row.add_child(button)
			buttons.append(button)
			var swatch := ColorRect.new()
			swatch.custom_minimum_size = Vector2(68, 30)
			swatch.color = colors[i]
			swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(swatch)
			swatches.append(swatch)
			button.pressed.connect(func():
				active[0] = i
				picker.color = colors[i]
			)
		var has_selection: bool = active[0] >= 0 and active[0] < colors.size()
		remove.disabled = not has_selection
		picker.visible = has_selection
		if has_selection:
			buttons[active[0]].set_pressed_no_signal(true)
			picker.color = colors[active[0]]
	rebuild.call()
	picker.color_changed.connect(func(color: Color):
		var i: int = active[0]
		if i < 0 or i >= colors.size():
			return
		colors[i] = Color.html(color.to_html(false))
		swatches[i].color = colors[i]
		buttons[i].text = "%d: #%s" % [i + 1, colors[i].to_html(false)]
	)
	add.pressed.connect(func():
		colors.append(Color.WHITE)
		active[0] = colors.size() - 1
		rebuild.call()
		scroll.ensure_control_visible.call_deferred(buttons[active[0]])
	)
	remove.pressed.connect(func():
		var i: int = active[0]
		if i < 0 or i >= colors.size():
			return
		colors.remove_at(i)
		active[0] = mini(i, colors.size() - 1)
		rebuild.call()
	)
	reset.pressed.connect(func():
		colors.clear()
		colors.assign(MARKER_COLORS)
		active[0] = 0
		rebuild.call()
	)
	dialog.add_child(layout)
	Global.control.add_child(dialog)
	dialog.confirmed.connect(func():
		var config := ConfigFile.new()
		config.set_value("palette", "count", colors.size())
		for i in colors.size():
			config.set_value("colors", str(i), colors[i])
		if config.save(PALETTE_PATH) == OK:
			_palette.assign(colors)
		else:
			Global.popup_error("登録色を保存できませんでした。")
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()


func _apply_marker_color(project: Project, indices: Array, custom_color: String) -> void:
	var color := Color.TRANSPARENT if custom_color.is_empty() else Color.html(custom_color)
	var changed: Array[BaseCel] = []
	for coord in indices:
		if coord[0] < 0 or coord[0] >= project.frames.size() or coord[1] < 0 or coord[1] >= project.layers.size():
			continue
		var target := project.frames[coord[0]].cels[coord[1]]
		if target.ui_color != color:
			changed.append(target)
	if changed.is_empty():
		return
	project.undo_redo.create_action("Set Cel Color")
	for target in changed:
		project.undo_redo.add_do_property(target, "ui_color", color)
		project.undo_redo.add_undo_property(target, "ui_color", target.ui_color)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, -1, -1, project))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, -1, -1, project))
	project.undo_redo.commit_action()


func _same_marker_plan() -> Dictionary:
	var project := Global.current_project
	var sources := {}
	var conflicts := {}
	var clicked_key := ""
	var clicked_marker := project.frames[frame].cels[layer].ui_color
	if clicked_marker.a > 0 and cel is PixelCel and _cel_has_drawing(cel):
		clicked_key = "%s:%d" % [clicked_marker.to_html(false), layer]
	for coord in _get_cel_indices():
		var f: int = coord[0]
		var l: int = coord[1]
		if project.frames[f].cels[l] is not PixelCel or not _cel_has_drawing(project.frames[f].cels[l]):
			continue
		var marker := project.frames[f].cels[l].ui_color
		if marker.a == 0:
			continue
		var key := "%s:%d" % [marker.to_html(false), l]
		if sources.has(key):
			if key != clicked_key:
				conflicts[key] = true
		else:
			sources[key] = Vector2i(f, l)
	if sources.has(clicked_key):
		sources[clicked_key] = Vector2i(frame, layer)
	var copies := {}
	for key in sources:
		var source: Vector2i = sources[key]
		var rgb := project.frames[source.x].cels[source.y].ui_color.to_html(false)
		for f in project.frames.size():
			if f == source.x:
				continue
			var marker := project.frames[f].cels[source.y].ui_color
			if marker.a > 0 and marker.to_html(false) == rgb:
				if project.frames[f].cels[source.y] is PixelCel:
					copies[Vector2i(f, source.y)] = source
	return {"copies": copies, "conflict": not conflicts.is_empty()}


func _copy_same_marker() -> void:
	var project := Global.current_project
	var plan := _same_marker_plan()
	if plan["conflict"]:
		var dialog := AcceptDialog.new()
		dialog.title = "コピー元が重複しています"
		dialog.dialog_text = "同じ色・同じレイヤーのコピー元は1セルだけ選択してください。右クリックしたセルの組み合わせは、そのセルが優先されます。"
		Global.control.add_child(dialog)
		dialog.confirmed.connect(dialog.queue_free)
		dialog.canceled.connect(dialog.queue_free)
		dialog.popup_centered()
		return
	var copies: Dictionary = plan["copies"]
	if copies.is_empty():
		return
	Global.transform_content_confirmed.emit()
	# Prepare independent copies before modifying any destination, including linked cels.
	var snapshots := {}
	for target: Vector2i in copies:
		var source_coord: Vector2i = copies[target]
		var source := project.frames[source_coord.x].cels[source_coord.y] as PixelCel
		snapshots[target] = source.copy_content()
	project.undo_redo.create_action("Draw")
	for target: Vector2i in copies:
		var dest := project.frames[target.x].cels[target.y] as PixelCel
		var old_content: Variant = dest.get_content()
		var old_texture := dest.image_texture
		var new_content: Variant = snapshots[target]
		var new_texture := ImageTexture.create_from_image(new_content[0])
		if dest.link_set != null:
			project.undo_redo.add_do_method(project.layers[target.y].link_cel.bind(dest, null))
			project.undo_redo.add_undo_method(project.layers[target.y].link_cel.bind(dest, dest.link_set))
		project.undo_redo.add_do_method(dest.set_content.bind(new_content, new_texture))
		project.undo_redo.add_undo_method(dest.set_content.bind(old_content, old_texture))
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, target.x, target.y, project))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, target.x, target.y, project))
	project.undo_redo.commit_action()


## Aseprite moves/copies the contents of cels to the destination instead of
## reordering the timeline. Use this path for ordinary, unlinked image cels.
## Linked/procedural cels keep the older Pixelorama implementation for safety.
static func _can_transfer_pixel_cels(indices: Array, paste_offset: Vector2i) -> bool:
	var project := Global.current_project
	if indices.is_empty() or paste_offset == Vector2i.ZERO:
		return false
	for indices_pair in indices:
		var source := Vector2i(int(indices_pair[0]), int(indices_pair[1]))
		var target := source + paste_offset
		if (
			source.x < 0
			or source.x >= project.frames.size()
			or source.y < 0
			or source.y >= project.layers.size()
			or target.x < 0
			or target.y < 0
			or target.y >= project.layers.size()
		):
			return false
		var source_cel: BaseCel = project.frames[source.x].cels[source.y]
		if source_cel is not PixelCel or source_cel.link_set != null:
			return false
		if project.layers[source.y].get_script() != project.layers[target.y].get_script():
			return false
		if target.x < project.frames.size():
			var target_cel: BaseCel = project.frames[target.x].cels[target.y]
			if target_cel is not PixelCel or target_cel.link_set != null:
				return false
		elif project.layers[target.y].new_cels_linked:
			return false
	return true


static func _pixel_cel_state(cel: PixelCel, content: Variant) -> Dictionary:
	return {
		"content": content,
		"opacity": cel.opacity,
		"z_index": cel.z_index,
		"user_data": cel.user_data,
		"ui_color": cel.ui_color,
	}


static func _transfer_pixel_cels(indices: Array, paste_offset: Vector2i, copy: bool) -> bool:
	if not _can_transfer_pixel_cels(indices, paste_offset):
		return false
	var project := Global.current_project
	var old_selection := project.selected_cels.duplicate(true)
	var old_frame := project.current_frame
	var old_layer := project.current_layer
	var max_target := project.frames.size() - 1
	var states := {}
	var changes := {}
	var selected_destinations := []
	# Snapshot every source before touching destinations, including overlapping ranges.
	for indices_pair in indices:
		var source := Vector2i(int(indices_pair[0]), int(indices_pair[1]))
		var cel: PixelCel = project.frames[source.x].cels[source.y] as PixelCel
		states[source] = _pixel_cel_state(cel, cel.copy_content())
	for indices_pair in indices:
		var source := Vector2i(int(indices_pair[0]), int(indices_pair[1]))
		var target := source + paste_offset
		max_target = maxi(max_target, target.x)
		selected_destinations.append([target.x, target.y])
		if not copy:
			var cel: PixelCel = project.frames[source.x].cels[source.y] as PixelCel
			changes[source] = {
				"content": cel.create_empty_content(),
				"opacity": 1.0,
				"z_index": 0,
				"user_data": "",
				"ui_color": Color.TRANSPARENT,
			}
	for indices_pair in indices:
		var source := Vector2i(int(indices_pair[0]), int(indices_pair[1]))
		changes[source + paste_offset] = states[source]

	# Global.undo_or_redo refreshes cel textures for the standard "Draw" action.
	project.undo_redo.create_action("Draw")
	var new_frames: Dictionary[int, Frame] = {}
	if max_target >= project.frames.size():
		var new_indices := PackedInt32Array()
		for i in range(project.frames.size(), max_target + 1):
			new_indices.append(i)
		new_frames = Global.animation_timeline.undo_redo_add_frames(new_indices)

	for coord: Vector2i in changes:
		var destination: PixelCel
		var created_frame := new_frames.has(coord.x)
		if created_frame:
			destination = new_frames[coord.x].cels[coord.y] as PixelCel
		else:
			destination = project.frames[coord.x].cels[coord.y] as PixelCel
		var before_content: Variant = destination.get_content()
		var after_state: Dictionary = changes[coord]
		project.undo_redo.add_do_method(destination.set_content.bind(after_state["content"]))
		if not created_frame:
			project.undo_redo.add_undo_method(destination.set_content.bind(before_content))
		for property_name: String in ["opacity", "z_index", "user_data", "ui_color"]:
			project.undo_redo.add_do_property(
				destination, property_name, after_state[property_name]
			)
			if not created_frame:
				project.undo_redo.add_undo_property(
					destination, property_name, destination.get(property_name)
				)
		project.undo_redo.add_do_method(
			Global.undo_or_redo.bind(false, coord.x, coord.y, project)
		)
		if not created_frame:
			project.undo_redo.add_undo_method(
				Global.undo_or_redo.bind(true, coord.x, coord.y, project)
			)
	project.undo_redo.add_do_property(project, "selected_cels", selected_destinations)
	project.undo_redo.add_do_method(
		project.change_cel.bind(selected_destinations[0][0], selected_destinations[0][1])
	)
	project.undo_redo.add_undo_property(project, "selected_cels", old_selection)
	project.undo_redo.add_undo_method(project.change_cel.bind(old_frame, old_layer))
	project.undo_redo.commit_action()
	return true


## Clones the cel content only (skips other properties like duration, opacity etc...)
static func _clone_cel_content(indices: Array, paste_offset := Vector2i.RIGHT) -> void:
	var project := Global.current_project
	project.undo_redo.create_action("Draw")
	var new_selected_cels := []
	var new_frames: Dictionary[int, Frame] = {}
	var new_frames_idx := PackedInt32Array()
	var max_dest_frame := project.frames.size() - 1
	var filtered_indices := []
	for cel_index in indices:
		# Calculate which indices are valid and which indices need new frames
		var new_frame_layer := [cel_index[0] + paste_offset.x, cel_index[1] + paste_offset.y]
		if (
			new_frame_layer[0] < 0
			or new_frame_layer[1] < 0
			or new_frame_layer[1] >= project.layers.size()
		):
			continue
		filtered_indices.append(cel_index)
		max_dest_frame = maxi(max_dest_frame, new_frame_layer[0])
	# The copy may extend beyond the last frame, requiring intermediate empty frames.
	for f in range(project.frames.size(), max_dest_frame + 1):
		new_frames_idx.append(f)
	if filtered_indices.is_empty():
		project.undo_redo.commit_action()
		return
	if new_frames_idx.size() > 0:
		new_frames = Global.animation_timeline.undo_redo_add_frames(new_frames_idx)
	for cel_index in filtered_indices:
		var frame_index: int = cel_index[0]
		var layer_index: int = cel_index[1]
		var new_frame_layer := [frame_index + paste_offset.x, layer_index + paste_offset.y]
		if !new_selected_cels.has(new_frame_layer):
			new_selected_cels.append(new_frame_layer)
		var selected_cel := project.frames[frame_index].cels[layer_index]
		var next_cel: BaseCel = null
		var is_using_new_frame := false
		if new_frames.has(new_frame_layer[0]):
			next_cel = new_frames.get(new_frame_layer[0]).cels[new_frame_layer[1]]
			is_using_new_frame = true
		else:
			next_cel = project.frames[new_frame_layer[0]].cels[new_frame_layer[1]]
		var old_content = next_cel.get_content()
		var new_content = selected_cel.copy_content()
		project.undo_redo.add_do_property(next_cel, "ui_color", selected_cel.ui_color)
		project.undo_redo.add_undo_property(next_cel, "ui_color", next_cel.ui_color)
		if next_cel.link_set == null or next_cel.link_set.is_empty():
			project.undo_redo.add_do_method(next_cel.set_content.bind(new_content))
			project.undo_redo.add_undo_method(next_cel.set_content.bind(old_content))
		else:
			for linked_cel in next_cel.link_set["cels"]:
				project.undo_redo.add_do_method(linked_cel.set_content.bind(new_content))
				project.undo_redo.add_undo_method(linked_cel.set_content.bind(old_content))
		project.undo_redo.add_do_method(
			Global.undo_or_redo.bind(false, new_frame_layer[0], new_frame_layer[1], project)
		)
		if not is_using_new_frame:
			project.undo_redo.add_undo_method(
				Global.undo_or_redo.bind(true, new_frame_layer[0], new_frame_layer[1], project)
			)
	project.undo_redo.add_do_property(project, "selected_cels", new_selected_cels)
	project.undo_redo.add_do_method(project.change_cel.bind(new_selected_cels[0][0]))
	project.undo_redo.add_undo_property(project, "selected_cels", indices)
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.commit_action()


func _delete_cel_content() -> void:
	# The context menu and the Delete key use the same safe multi-cel
	# implementation, including linked cels and Undo/Redo.
	Global.animation_timeline.clear_cel_contents(_get_cel_indices())

static func _cel_has_drawing(target: BaseCel) -> bool:
	if target is GroupCel or target is AudioCel:
		return false
	var image := target.get_image()
	return is_instance_valid(image) and not image.is_empty() and not image.is_invisible()


func _refresh_cel_color() -> void:
	ui_color_rect.color = cel.ui_color
	ui_color_rect.visible = cel is not GroupCel and cel.ui_color.a > 0


func _dim_checker() -> void:
	_refresh_cel_color()
	# Content replacement (including same-marker copy and linking) can replace
	# the texture resource itself. Rebind the thumbnail on texture updates.
	if cel is PixelCel:
		cel_texture.texture = cel.image_texture
	var image := cel.get_image()
	if image == null:
		return
	if image.is_empty() or image.is_invisible():
		transparent_checker.visible = false
	else:
		transparent_checker.visible = true


func _get_drag_data(_position: Vector2) -> Variant:
	if DisplayServer.is_touchscreen_available() and not button_pressed:
		return null
	# Dragging the inside of a cel selects a rectangle of timeline cels.
	# The selected cel's outer border still starts the existing move/swap operation.
	if not _drag_started_on_selected_border and not DisplayServer.is_touchscreen_available():
		# Start updating the visual range immediately, not only after the
		# cursor enters a second cel. The committed range stays untouched.
		_preview_cel_rectangle([frame, layer], _range_drag_additive, _range_drag_base_cels)
		return ["CelRectangle", [frame, layer], _range_drag_additive, _range_drag_base_cels]
	var button := Button.new()
	button.size = size
	button.theme = Global.control.theme
	var texture_rect := TextureRect.new()
	texture_rect.size = cel_texture.size
	texture_rect.position = cel_texture.position
	texture_rect.expand = true
	texture_rect.texture = cel_texture.texture
	button.add_child(texture_rect)
	set_drag_preview(button)
	# Keep the clicked cel as the drag anchor, even when several cels are selected.
	return ["Cel", _get_cel_indices(), [frame, layer]]


func _preview_cel_rectangle(
	origin: Array, additive := false, base_cels: Array = []
) -> bool:
	if origin.size() != 2:
		return false
	var timeline := Global.animation_timeline
	var cel_vbox: VBoxContainer = timeline.cel_vbox
	var row_index: int = cel_vbox.get_child_count() - 1 - origin[1]
	if row_index < 0 or row_index >= cel_vbox.get_child_count():
		return false
	var row: Control = cel_vbox.get_child(row_index)
	if origin[0] < 0 or origin[0] >= row.get_child_count():
		return false
	var first_cel: Control = row.get_child(origin[0])
	var rect := first_cel.get_global_rect().merge(get_global_rect())
	# A Shift drag must show the union of the old selection and the new
	# rectangle. Let each cel render its own perimeter so disjoint regions
	# keep separate outlines instead of a single rectangle around both.
	if additive:
		timeline.selection_drag_highlight.hide()
		timeline.update_drag_cel_range_preview(origin, frame, layer, true, base_cels)
		return true
	# Preview ordinary rectangle selection without committing it yet.
	timeline.update_drag_cel_range_preview(origin, frame, layer)
	# Do not paint the selection preview over layer names or outside the timeline.
	rect = rect.intersection(timeline.frame_scroll_container.get_global_rect())
	rect = rect.intersection(timeline.timeline_scroll.get_global_rect())
	timeline.selection_drag_highlight.global_position = rect.position
	timeline.selection_drag_highlight.size = rect.size
	timeline.selection_drag_highlight.visible = rect.has_area()
	# Redraw the yellow perimeter as the drag changes the selection rectangle.
	# No blue overlay is painted, so the cel grid remains visible.
	timeline.selection_drag_highlight.queue_redraw()
	return true


func _select_cel_rectangle(origin: Array, additive := false, base_cels: Array = []) -> void:
	if origin.size() != 2:
		return
	var project := Global.current_project
	var new_selected_cels: Array = base_cels.duplicate(true) if additive else []
	var selected_lookup: Dictionary[Vector2i, bool] = {}
	for selected_cel in new_selected_cels:
		selected_lookup[Vector2i(int(selected_cel[0]), int(selected_cel[1]))] = true
	var cel_vbox: VBoxContainer = Global.animation_timeline.cel_vbox
	for l in range(mini(origin[1], layer), maxi(origin[1], layer) + 1):
		var row: Control = cel_vbox.get_child(cel_vbox.get_child_count() - 1 - l)
		if not row.visible:
			continue
		for f in range(mini(origin[0], frame), maxi(origin[0], frame) + 1):
			var key := Vector2i(f, l)
			if not selected_lookup.has(key):
				new_selected_cels.append([f, l])
				selected_lookup[key] = true
	if new_selected_cels.is_empty():
		return
	Global.animation_timeline.select_cel_range_source()
	project.selected_cels = new_selected_cels
	project.change_cel(frame, layer)

func _can_drop_data(pos: Vector2, data) -> bool:
	var project := Global.current_project
	if typeof(data) != TYPE_ARRAY or data.size() < 2:
		Global.animation_timeline.drag_highlight.visible = false
		return false
	if data[0] == "CelRectangle":
		Global.animation_timeline.drag_highlight.visible = false
		return _preview_cel_rectangle(
			data[1], bool(data[2]) if data.size() > 2 else false,
			data[3] if data.size() > 3 else []
		)
	if data[0] != "Cel":
		Global.animation_timeline.drag_highlight.visible = false
		return false
	# Ensure that the target and its neighbors remain visible.
	Global.animation_timeline.frame_scroll_container.ensure_control_visible(self)
	var frame_container := get_parent()
	if pos.x > size.x / 2.0 and get_index() + 1 < frame_container.get_child_count():
		Global.animation_timeline.frame_scroll_container.ensure_control_visible(
			frame_container.get_child(get_index() + 1)
		)
	if pos.x < size.x / 2.0 and get_index() - 1 >= 0:
		Global.animation_timeline.frame_scroll_container.ensure_control_visible(
			frame_container.get_child(get_index() - 1)
		)
	var cel_vbox := frame_container.get_parent()
	var frame_container_index := frame_container.get_index()
	if pos.y > size.y / 2.0 and frame_container_index + 1 < cel_vbox.get_child_count():
		Global.animation_timeline.timeline_scroll.ensure_control_visible(
			cel_vbox.get_child(frame_container_index + 1)
		)
	if pos.y < size.y / 2.0 and frame_container_index - 1 > 0:
		Global.animation_timeline.timeline_scroll.ensure_control_visible(
			cel_vbox.get_child(frame_container_index - 1)
		)

	var drop_cels: Array = data[1].duplicate(true)
	drop_cels.sort_custom(_sort_cel_indices_by_frame)
	var drag_anchor: Array = data[2] if data.size() > 2 else drop_cels[0]
	var drop_frames: PackedInt32Array = []
	var drop_layers: PackedInt32Array = []
	for cel_idx in drop_cels:
		drop_frames.append(cel_idx[0])
		drop_layers.append(cel_idx[1])

	# Get offset
	var offset: Vector2i = Vector2i.ZERO
	if drop_cels.size() > 0:
		offset.x = frame - drag_anchor[0]
		offset.y = layer - drag_anchor[1]

	var drop_layer := drop_layers[0]
	# Check if all dropped cels are on the same layer
	var different_layers := false
	for l in drop_layers:
		if l != layer:
			different_layers = true
	var copy_drag := Global.is_ctrl_or_cmd_pressed() or Input.is_key_pressed(KEY_ALT)
	var pixel_transfer := _can_transfer_pixel_cels(drop_cels, offset)
	var is_swapping_or_cloning := pixel_transfer or copy_drag or different_layers

	if is_swapping_or_cloning:
		for cel_idx in drop_cels:
			var dest_frame: int = cel_idx[0] + offset.x
			var dest_layer: int = cel_idx[1] + offset.y
			if dest_frame < 0 or dest_layer < 0 or dest_layer >= project.layers.size():
				Global.animation_timeline.drag_highlight.visible = false
				return false
			if not (copy_drag or pixel_transfer) and dest_frame >= project.frames.size():
				Global.animation_timeline.drag_highlight.visible = false
				return false
			# Can't move to the same cel
			if not (copy_drag or pixel_transfer) and drop_cels.has([cel_idx[0] + offset.x, cel_idx[1] + offset.y]):
				Global.animation_timeline.drag_highlight.visible = false
				return false
			# Can't move different types of layers between them
			if (
				project.layers[cel_idx[1]].get_script()
				!= project.layers[cel_idx[1] + offset.y].get_script()
			):
				Global.animation_timeline.drag_highlight.visible = false
				return false
	else:
		# Can't move to the same cel
		for d_frame in drop_frames:
			if d_frame == frame and drop_layers[-1] == layer:
				Global.animation_timeline.drag_highlight.visible = false
				return false
		# Can't move different types of layers between them
		for d_layer in drop_layers:
			if project.layers[d_layer].get_script() != project.layers[layer].get_script():
				Global.animation_timeline.drag_highlight.visible = false
				return false

	# Check if any of the dropped cels are linked
	var are_dropped_cels_linked := false
	for f in drop_frames:
		if project.frames[f].cels[drop_layer].link_set != null:
			are_dropped_cels_linked = true

	if (  # If both cels are on the same layer, or both are not linked
		drop_layer == layer
		or (project.frames[frame].cels[layer].link_set == null and not are_dropped_cels_linked)
	):
		var region: Rect2
		if is_swapping_or_cloning:  # Copy or swap cels
			var copy_drop_cels := drop_cels.duplicate(true)
			Global.animation_timeline.set_cels_highlight(copy_drop_cels, offset)
			# Draw the target rectangles relative to this overlay.
			region = Global.animation_timeline.frame_scroll_container.get_global_rect()
		else:  # Move cels using the old insertion/reordering path
			Global.animation_timeline.drag_highlight.color = Color(
				0.0, 0.741176, 1.0, 0.501961
			)
			if _get_region_rect(0, 0.5).has_point(get_global_mouse_position()):  # Left
				region = _get_region_rect(-0.125, 0.125)
				region.position.x -= 2  # Container spacing
			else:  # Right
				region = _get_region_rect(0.875, 1.125)
				region.position.x += 2  # Container spacing
		Global.animation_timeline.drag_highlight.global_position = region.position
		Global.animation_timeline.drag_highlight.size = region.size
		Global.animation_timeline.drag_highlight.visible = true
		return true

	Global.animation_timeline.drag_highlight.visible = false
	return false


func _drop_data(_pos: Vector2, data) -> void:
	if data[0] == "CelRectangle":
		_select_cel_rectangle(
			data[1], bool(data[2]) if data.size() > 2 else false,
			data[3] if data.size() > 3 else []
		)
		Global.animation_timeline.selection_drag_highlight.hide()
		return
	var drop_cels: Array = data[1].duplicate(true)
	drop_cels.sort_custom(_sort_cel_indices_by_frame)
	var drag_anchor: Array = data[2] if data.size() > 2 else drop_cels[0]
	var drop_frames: PackedInt32Array = []
	var drop_layers: PackedInt32Array = []
	for cel_idx in drop_cels:
		drop_frames.append(cel_idx[0])
		drop_layers.append(cel_idx[1])
	var different_layers := false
	for l in drop_layers:
		if l != layer:
			different_layers = true
	# Get offset
	var offset: Vector2i = Vector2i.ZERO
	if drop_cels.size() > 0:
		offset.x = frame - drag_anchor[0]
		offset.y = layer - drag_anchor[1]
	var project := Global.current_project
	# Aseprite moves/copies the cel content, rather than reordering frame slots.
	var copy_drag := Global.is_ctrl_or_cmd_pressed() or Input.is_key_pressed(KEY_ALT)
	if _transfer_pixel_cels(drop_cels, offset, copy_drag):
		return
	# Fallback for linked, group, or other non-pixel cels.
	if copy_drag:
		if offset != Vector2i.ZERO:
			_clone_cel_content(drop_cels, offset)
		return
	project.undo_redo.create_action("Move Cels")
	if different_layers:  # Preserve the old cross-layer swap for plain movement
		var swap_cel_positions := []
		for cel_idx in drop_cels:
			var drop_point_frame: int = cel_idx[0] + offset.x
			var drop_point_layer: int = cel_idx[1] + offset.y
			# If Swapping is done with currently non-existing cels, ignore those
			if drop_point_frame < 0 or drop_point_frame >= project.frames.size():
				continue
			if drop_point_layer < 0 or drop_point_layer >= project.layers.size():
				continue
			# if layer types are incompatible
			if (
				project.layers[drop_point_layer].get_layer_type()
				!= project.layers[cel_idx[1]].get_layer_type()
			):
				continue
			swap_cel_positions.append([drop_point_frame, drop_point_layer])
			project.undo_redo.add_do_method(
				project.swap_cel.bind(drop_point_frame, drop_point_layer, cel_idx[0], cel_idx[1])
			)
			project.undo_redo.add_undo_method(
				project.swap_cel.bind(drop_point_frame, drop_point_layer, cel_idx[0], cel_idx[1])
			)
		project.undo_redo.add_do_property(project, "selected_cels", swap_cel_positions)
	else:  # Move cels
		var to_frame: int
		if _get_region_rect(0, 0.5).has_point(get_global_mouse_position()):  # Left
			to_frame = frame
		else:  # Right
			to_frame = frame + 1
		for drop_frame in drop_frames:
			if drop_frame < frame:
				to_frame -= 1
		var to_frames := range(to_frame, to_frame + drop_frames.size())
		project.undo_redo.add_do_method(
			project.move_cels_same_layer.bind(drop_frames, to_frames, layer)
		)
		project.undo_redo.add_undo_method(
			project.move_cels_same_layer.bind(to_frames, drop_frames, layer)
		)

	project.undo_redo.add_do_method(project.change_cel.bind(frame, layer))
	project.undo_redo.add_undo_method(
		project.change_cel.bind(project.current_frame, project.current_layer)
	)
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func _get_region_rect(x_begin: float, x_end: float) -> Rect2:
	var rect := get_global_rect()
	rect.position.x += rect.size.x * x_begin
	rect.size.x *= x_end - x_begin
	return rect


func _get_cel_indices(add_current_cel := false) -> Array:
	var indices := Global.current_project.selected_cels.duplicate()
	if not [frame, layer] in indices:
		if add_current_cel:
			indices.append([frame, layer])
		else:
			indices = [[frame, layer]]
	return indices


func _sort_cel_indices_by_frame(a: Array, b: Array) -> bool:
	var frame_a: int = a[0]
	var frame_b: int = b[0]
	if frame_a < frame_b:
		return true
	return false


func _is_playing_audio() -> void:
	var project := Global.current_project
	var frame_class := project.frames[frame]
	var layer_class := project.layers[layer] as AudioLayer
	var audio_length := layer_class.get_audio_length()
	var frame_pos := frame_class.position_in_seconds(project, layer_class.playback_frame)
	var audio_color := Color.LIGHT_GRAY
	var pressed_stylebox := Global.control.theme.get_stylebox(&"pressed", &"CelButton")
	if pressed_stylebox is StyleBoxFlat:
		audio_color = pressed_stylebox.border_color
	var is_last_frame := frame + 1 >= project.frames.size()
	if not is_last_frame:
		is_last_frame = (
			project.frames[frame + 1].position_in_seconds(project, layer_class.playback_frame)
			>= audio_length
		)
	if frame_pos == 0 or (is_last_frame and frame_pos < audio_length and audio_length >= 1.0):
		cel_texture.texture = preload("res://assets/graphics/misc/musical_note.png")
		cel_texture.self_modulate = audio_color
		linked_rect.visible = false
	else:
		linked_rect.visible = frame_pos < audio_length and frame_pos > 0
		linked_rect.color = audio_color
		cel_texture.texture = null
