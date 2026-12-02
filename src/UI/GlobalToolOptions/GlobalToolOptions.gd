extends PanelContainer

var _visibility_status: Button
var _clipping_status: Button
var _clip_invert_status: Button
var _clip_inverted := false
var _reference_status: Button
var _references_visible := true
var _visibility_active := false
var _clipping_active := false

@onready var grid_container: GridContainer = find_child("GridContainer")
@onready var horizontal_mirror: BaseButton = grid_container.get_node("Horizontal")
@onready var vertical_mirror: BaseButton = grid_container.get_node("Vertical")
@onready var diagonal_xy_mirror: BaseButton = grid_container.get_node("DiagonalXY")
@onready var diagonal_x_minus_y_mirror: BaseButton = grid_container.get_node("DiagonalXMinusY")
@onready var mirror_options: MenuButton = %MirrorOptions
@onready var pixel_perfect: BaseButton = grid_container.get_node("PixelPerfect")
@onready var alpha_lock: BaseButton = grid_container.get_node("AlphaLock")
@onready var dynamics: Button = $"%Dynamics"
@onready var dynamics_panel: PopupPanel = $DynamicsPanel


func _ready() -> void:
	Tools.options_reset.connect(reset_options)
	mirror_options.get_popup().id_pressed.connect(_on_mirror_options_id_pressed)
	# Resize tools panel when window gets resized
	get_tree().get_root().size_changed.connect(_on_resized)
	horizontal_mirror.button_pressed = Tools.horizontal_mirror
	vertical_mirror.button_pressed = Tools.vertical_mirror
	diagonal_xy_mirror.button_pressed = Tools.diagonal_xy_mirror
	diagonal_x_minus_y_mirror.button_pressed = Tools.diagonal_x_minus_y_mirror
	pixel_perfect.button_pressed = Tools.pixel_perfect
	alpha_lock.button_pressed = Tools.alpha_locked
	_setup_temporary_status_icons()
	_on_resized()


## Keep the status indicators together in one grid cell, separated from
## the existing drawing option buttons. Clicking uses the same toggles as shortcuts.
func _setup_temporary_status_icons() -> void:
	var group := HBoxContainer.new()
	group.name = "TemporaryFunctionStatus"
	group.add_theme_constant_override("separation", 4)
	var separator := VSeparator.new()
	separator.custom_minimum_size.x = 6
	group.add_child(separator)
	_visibility_status = Button.new()
	_visibility_status.flat = true
	_visibility_status.focus_mode = Control.FOCUS_NONE
	_visibility_status.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_visibility_status.custom_minimum_size = Vector2(26, 32)
	_visibility_status.mouse_filter = Control.MOUSE_FILTER_STOP
	_visibility_status.pressed.connect(_toggle_temporary_status.bind("_toggle_target_layer_visibility"))
	group.add_child(_visibility_status)
	_visibility_status.draw.connect(_draw_visibility_status)
	_clipping_status = Button.new()
	_clipping_status.flat = true
	_clipping_status.focus_mode = Control.FOCUS_NONE
	_clipping_status.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_clipping_status.custom_minimum_size = Vector2(26, 32)
	_clipping_status.mouse_filter = Control.MOUSE_FILTER_STOP
	_clipping_status.pressed.connect(_toggle_temporary_status.bind("_toggle_anywhere_clipping"))
	group.add_child(_clipping_status)
	_clipping_status.draw.connect(_draw_clipping_status)
	_clip_invert_status = Button.new()
	_clip_invert_status.name = "InvertAnywhereClipping"
	_clip_invert_status.flat = true
	_clip_invert_status.focus_mode = Control.FOCUS_NONE
	_clip_invert_status.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_clip_invert_status.custom_minimum_size = Vector2(26, 32)
	_clip_invert_status.mouse_filter = Control.MOUSE_FILTER_STOP
	_clip_invert_status.pressed.connect(_toggle_clip_inversion)
	group.add_child(_clip_invert_status)
	_clip_invert_status.draw.connect(_draw_clip_inversion_status)
	_reference_status = Button.new()
	_reference_status.flat = true
	_reference_status.focus_mode = Control.FOCUS_NONE
	_reference_status.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_reference_status.custom_minimum_size = Vector2(26, 32)
	_reference_status.mouse_filter = Control.MOUSE_FILTER_STOP
	_reference_status.pressed.connect(_toggle_reference_images)
	group.add_child(_reference_status)
	_reference_status.draw.connect(_draw_reference_status)
	grid_container.add_child(group)
	_update_temporary_status()


func _toggle_temporary_status(method: String) -> void:
	if not is_instance_valid(Global.control) or not is_instance_valid(Global.current_project):
		return
	Global.control.call(method)
	_update_temporary_status()


func _toggle_clip_inversion() -> void:
	var project := Global.current_project
	if not is_instance_valid(project):
		return
	Global.transform_content_confirmed.emit()
	project.anywhere_clip_inverted = not project.anywhere_clip_inverted
	_update_temporary_status()


func _toggle_reference_images() -> void:
	# Route through the existing View menu so its checkmark stays synchronized.
	var menu := Global.control.find_child("TopMenuContainer", true, false)
	if is_instance_valid(menu) and menu.has_method("view_menu_id_pressed"):
		menu.call("view_menu_id_pressed", Global.ViewMenu.SHOW_REFERENCE_IMAGES)
	_update_temporary_status()


func _process(_delta: float) -> void:
	_update_temporary_status()


func _update_temporary_status() -> void:
	if not is_instance_valid(_visibility_status) or not is_instance_valid(_clipping_status):
		return
	var project := Global.current_project
	var visibility_active := false
	var clipping_active := false
	if is_instance_valid(project):
		var has_targets := false
		var all_hidden := true
		for layer in project.layers:
			if layer.visibility_target:
				has_targets = true
				if layer.visible:
					all_hidden = false
		visibility_active = has_targets and all_hidden
		clipping_active = project.is_anywhere_clip_masking()
	if visibility_active != _visibility_active or _visibility_status.tooltip_text.is_empty():
		_visibility_active = visibility_active
		_visibility_status.tooltip_text = "一時的非表示：発動中" if visibility_active else "一時的非表示：解除中"
		_visibility_status.queue_redraw()
	if clipping_active != _clipping_active or _clipping_status.tooltip_text.is_empty():
		_clipping_active = clipping_active
		_clipping_status.tooltip_text = "一時的クリッピング：発動中" if clipping_active else "一時的クリッピング：解除中"
		_clipping_status.queue_redraw()
	if is_instance_valid(_clip_invert_status):
		var inverted := is_instance_valid(project) and project.anywhere_clip_inverted
		if inverted != _clip_inverted or _clip_invert_status.tooltip_text.is_empty():
			_clip_inverted = inverted
			_clip_invert_status.tooltip_text = "一時的クリッピング：反転（外側に描画）" if inverted else "一時的クリッピング：通常（内側に描画）"
			_clip_invert_status.queue_redraw()
	if is_instance_valid(_reference_status):
		if _references_visible != Global.show_reference_images or _reference_status.tooltip_text.is_empty():
			_references_visible = Global.show_reference_images
			_reference_status.tooltip_text = "参照画像：表示中（クリックで非表示）" if _references_visible else "参照画像：非表示（クリックで表示）"
			_reference_status.queue_redraw()


func _draw_visibility_status() -> void:
	if _visibility_active:
		var bounds := Rect2(Vector2(1, 4), _visibility_status.size - Vector2(2, 8))
		_visibility_status.draw_rect(bounds, Color(1.0, 0.78, 0.22, 0.16))
		_visibility_status.draw_rect(bounds, Color(1.0, 0.78, 0.22), false, 1.0)
	LayerButton.draw_visibility_reference_icon(_visibility_status, _visibility_active)


func _draw_clipping_status() -> void:
	if _clipping_active:
		var bounds := Rect2(Vector2(1, 4), _clipping_status.size - Vector2(2, 8))
		_clipping_status.draw_rect(bounds, Color(0.34, 0.81, 0.90, 0.16))
		_clipping_status.draw_rect(bounds, Color(0.34, 0.81, 0.90), false, 1.0)
	LayerButton.draw_anywhere_clip_reference_icon(_clipping_status, _clipping_active)


func _draw_clip_inversion_status() -> void:
	var center := _clip_invert_status.size / 2.0
	var ink := Color(0.34, 0.81, 0.90) if _clip_inverted else Color(0.53, 0.53, 0.53)
	if _clip_inverted:
		var bounds := Rect2(Vector2(1, 4), _clip_invert_status.size - Vector2(2, 8))
		_clip_invert_status.draw_rect(bounds, Color(ink, 0.16))
		_clip_invert_status.draw_rect(bounds, ink, false, 1.0)
	var outer := Rect2(center - Vector2(7, 7), Vector2(14, 14))
	_clip_invert_status.draw_rect(outer, ink, false, 1.0)
	_clip_invert_status.draw_rect(Rect2(center - Vector2(4, 4), Vector2(8, 8)), ink, not _clip_inverted, 1.0)
	if _clip_inverted:
		for offset in [Vector2(-6, -6), Vector2(5, -6), Vector2(-6, 5), Vector2(5, 5)]:
			_clip_invert_status.draw_rect(Rect2(center + offset, Vector2(2, 2)), ink)


func _draw_reference_status() -> void:
	var center := _reference_status.size / 2.0
	var ink := Color(0.55, 0.88, 0.56) if _references_visible else Color(0.53, 0.53, 0.53)
	if _references_visible:
		var bounds := Rect2(Vector2(1, 4), _reference_status.size - Vector2(2, 8))
		_reference_status.draw_rect(bounds, Color(ink, 0.16))
		_reference_status.draw_rect(bounds, ink, false, 1.0)
	_reference_status.draw_rect(Rect2(center + Vector2(-7, -6), Vector2(14, 12)), ink, false, 1.5)
	_reference_status.draw_circle(center + Vector2(3, -2), 1.5, ink)
	_reference_status.draw_polyline(PackedVector2Array([
		center + Vector2(-6, 4), center + Vector2(-2, -1),
		center + Vector2(1, 3), center + Vector2(3, 1), center + Vector2(6, 4)
	]), ink, 1.5)
	if not _references_visible:
		_reference_status.draw_line(center + Vector2(-8, 8), center + Vector2(8, -8), Color(0.18, 0.18, 0.18), 3.0)
		_reference_status.draw_line(center + Vector2(-8, 8), center + Vector2(8, -8), ink, 1.5)


func reset_options() -> void:
	horizontal_mirror.button_pressed = false
	vertical_mirror.button_pressed = false
	pixel_perfect.button_pressed = false
	alpha_lock.button_pressed = false


func _on_resized() -> void:
	var column_n := (size.x - 88.0) / 36.5
	if column_n < 1:
		column_n = 1
	grid_container.columns = column_n


func _on_Horizontal_toggled(toggled_on: bool) -> void:
	Tools.horizontal_mirror = toggled_on
	Global.config_cache.set_value("tools", "horizontal_mirror", toggled_on)
	Global.show_y_symmetry_axis = toggled_on
	Global.current_project.y_symmetry_axis.visible = (
		Global.show_y_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = horizontal_mirror.get_node("TextureRect")
	var file_name := "horizontal_mirror_on.png"
	if not toggled_on:
		file_name = "horizontal_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_Vertical_toggled(toggled_on: bool) -> void:
	Tools.vertical_mirror = toggled_on
	Global.config_cache.set_value("tools", "vertical_mirror", toggled_on)
	Global.show_x_symmetry_axis = toggled_on
	# If the button is not pressed but another button is, keep the symmetry guide visible
	Global.current_project.x_symmetry_axis.visible = (
		Global.show_x_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = vertical_mirror.get_node("TextureRect")
	var file_name := "vertical_mirror_on.png"
	if not toggled_on:
		file_name = "vertical_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_diagonal_xy_toggled(toggled_on: bool) -> void:
	Tools.diagonal_xy_mirror = toggled_on
	Global.config_cache.set_value("tools", "diagonal_xy_mirror", toggled_on)
	Global.show_xy_symmetry_axis = toggled_on
	# If the button is not pressed but another button is, keep the symmetry guide visible
	Global.current_project.diagonal_xy_symmetry_axis.visible = (
		Global.show_xy_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = diagonal_xy_mirror.get_node("TextureRect")
	var file_name := "xy_mirror_on.png"
	if not toggled_on:
		file_name = "xy_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_diagonal_x_minus_y_toggled(toggled_on: bool) -> void:
	Tools.diagonal_x_minus_y_mirror = toggled_on
	Global.config_cache.set_value("tools", "diagonal_x_minus_y_mirror", toggled_on)
	Global.show_x_minus_y_symmetry_axis = toggled_on
	# If the button is not pressed but another button is, keep the symmetry guide visible
	Global.current_project.diagonal_x_minus_y_symmetry_axis.visible = (
		Global.show_x_minus_y_symmetry_axis and Global.show_guides
	)

	var texture_button: TextureRect = diagonal_x_minus_y_mirror.get_node("TextureRect")
	var file_name := "x_minus_y_mirror_on.png"
	if not toggled_on:
		file_name = "x_minus_y_mirror_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_PixelPerfect_toggled(button_pressed: bool) -> void:
	Tools.pixel_perfect = button_pressed
	Global.config_cache.set_value("tools", "pixel_perfect", button_pressed)
	var texture_button: TextureRect = pixel_perfect.get_node("TextureRect")
	var file_name := "pixel_perfect_on.png"
	if !button_pressed:
		file_name = "pixel_perfect_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_alpha_lock_toggled(toggled_on: bool) -> void:
	Tools.alpha_locked = toggled_on
	Global.config_cache.set_value("tools", "alpha_locked", toggled_on)
	var texture_button: TextureRect = alpha_lock.get_node("TextureRect")
	var file_name := "alpha_lock_on.png"
	if not toggled_on:
		file_name = "alpha_lock_off.png"
	Global.change_button_texturerect(texture_button, file_name)


func _on_Dynamics_pressed() -> void:
	var pos := dynamics.global_position + Vector2(0, 32)
	dynamics_panel.popup_on_parent(Rect2(pos, dynamics_panel.size))


func _on_mirror_options_id_pressed(id: int) -> void:
	var project := Global.current_project
	if id == 0:
		project.x_symmetry_point = project.size.x - 1
		project.y_symmetry_point = project.size.y - 1
		project.xy_symmetry_point = project.size * 0.5
	elif id == 1:
		project.x_symmetry_point = Global.camera.camera_screen_center.x * 2
		project.y_symmetry_point = Global.camera.camera_screen_center.y * 2
		project.xy_symmetry_point = Global.camera.camera_screen_center
	project.x_minus_y_symmetry_point = project.xy_symmetry_point
	for i in project.y_symmetry_axis.points.size():
		var new_pos := project.y_symmetry_axis.points[i]
		new_pos.x = project.x_symmetry_point / 2 + 0.5
		project.y_symmetry_axis.set_point_position(i, new_pos)
	for i in project.x_symmetry_axis.points.size():
		var new_pos := project.x_symmetry_axis.points[i]
		new_pos.y = project.y_symmetry_point / 2 + 0.5
		project.x_symmetry_axis.set_point_position(i, new_pos)

	project.diagonal_xy_symmetry_axis.set_point_position(0, Vector2(19999, -19999))
	project.diagonal_xy_symmetry_axis.set_point_position(
		1, Vector2(-19999, 19999) + project.xy_symmetry_point * 2.0
	)
	project.diagonal_x_minus_y_symmetry_axis.set_point_position(0, Vector2(-19999, -19999))
	project.diagonal_x_minus_y_symmetry_axis.set_point_position(
		1, Vector2(19999, 19999) + project.x_minus_y_symmetry_point * 2.0
	)
