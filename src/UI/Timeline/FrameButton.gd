extends Button

enum { PROPERTIES, REMOVE, CLONE, MOVE_LEFT, MOVE_RIGHT, NEW_TAG, IMPORT_TAG, REVERSE, CENTER, REVERSE_COPY }

## The compact timeline uses 20px frame buttons. Normal styleboxes reserve 12px
## of horizontal content margins, leaving too little space for 2-digit labels.
const COMPACT_FONT_SIZE := 11
const COMPACT_HORIZONTAL_TEXT_MARGIN := 1.0
const COMPACT_STYLEBOX_NAMES := [&"normal", &"hover", &"pressed"]
var frame := 0
const HEADER_DRAG_BORDER := 5.0
var _drag_started_on_selected_border := false
var _timing_project: Project
var _timing_frames: Array[Frame] = []
var _timing_original: Array[float] = []
var _timing_start_x := 0.0
var _timing_dragged := false
var _timing_label: Label
var _timing_overlay: CanvasLayer
var _timing_panel: PanelContainer
var _timing_target: Frame

@onready var popup_menu: PopupMenu = $PopupMenu
@onready var frame_properties := Global.control.find_child("FrameProperties") as ConfirmationDialog
@onready var tag_properties := Global.control.find_child("TagProperties") as ConfirmationDialog
@onready var append_tag_dialog := Global.control.find_child("ImportTagDialog") as AcceptDialog


func _ready() -> void:
	if DisplayServer.is_touchscreen_available():
		mouse_filter = Control.MOUSE_FILTER_PASS
	Global.cel_switched.connect(func(): z_index = 1 if button_pressed else 0)
	custom_minimum_size.x = Global.animation_timeline.cel_size
	text = str(frame + 1)
	apply_compact_layout(Global.animation_timeline.compact_timeline)
	button_mask = MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE
	pressed.connect(_button_pressed)
	# Insert before Center Frames using supported PopupMenu APIs.
	popup_menu.remove_item(popup_menu.get_item_index(CENTER))
	popup_menu.add_item("反転コピー", REVERSE_COPY)
	popup_menu.add_item("Center Frames", CENTER)
	mouse_entered.connect(_update_tooltip)


## Show complete 1- and 2-digit frame numbers in the compact 20px timeline.
## Restore the inherited theme styles when switching back to regular size.
func apply_compact_layout(enabled: bool) -> void:
	for style_name: StringName in COMPACT_STYLEBOX_NAMES:
		remove_theme_stylebox_override(style_name)
	if enabled:
		add_theme_font_size_override(&"font_size", COMPACT_FONT_SIZE)
		for style_name: StringName in COMPACT_STYLEBOX_NAMES:
			var stylebox := get_theme_stylebox(style_name).duplicate() as StyleBox
			stylebox.content_margin_left = COMPACT_HORIZONTAL_TEXT_MARGIN
			stylebox.content_margin_right = COMPACT_HORIZONTAL_TEXT_MARGIN
			add_theme_stylebox_override(style_name, stylebox)
		alignment = HORIZONTAL_ALIGNMENT_CENTER
	else:
		remove_theme_font_size_override(&"font_size")
		alignment = HORIZONTAL_ALIGNMENT_RIGHT if frame >= 99 else HORIZONTAL_ALIGNMENT_CENTER


func _process(_delta: float) -> void:
	if is_instance_valid(_timing_project) and (not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) or _timing_project != Global.current_project):
		_cancel_timing_drag()
	var project := Global.current_project
	if is_instance_valid(project) and frame >= 0 and frame < project.frames.size():
		self_modulate.a = 0.45 if project.frames[frame].playback_ignored else 1.0


func _cancel_timing_drag() -> void:
	for i in _timing_frames.size():
		_timing_frames[i].duration = _timing_original[i]
	_timing_project = null
	_timing_target = null
	_timing_frames.clear()
	_timing_original.clear()
	_hide_timing_feedback()


func _exit_tree() -> void:
	if is_instance_valid(_timing_project):
		_cancel_timing_drag()


func _toggle_playback_ignored() -> void:
	var project := Global.current_project
	var target := project.frames[frame]
	project.undo_redo.create_action("Toggle Frame Playback")
	project.undo_redo.add_do_property(target, "playback_ignored", not target.playback_ignored)
	project.undo_redo.add_undo_property(target, "playback_ignored", target.playback_ignored)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()
	_update_tooltip()


func _begin_timing_drag() -> void:
	_timing_project = Global.current_project
	_timing_target = _timing_project.frames[frame]
	_timing_start_x = get_global_mouse_position().x
	_timing_dragged = false
	_timing_frames.clear()
	_timing_original.clear()
	for index in _get_frame_indices():
		var target := _timing_project.frames[index]
		_timing_frames.append(target)
		_timing_original.append(target.duration)


func _input(event: InputEvent) -> void:
	if not is_instance_valid(_timing_project):
		return
	if event is InputEventMouseMotion:
		var dx := get_global_mouse_position().x - _timing_start_x
		if absf(dx) >= 3.0:
			_timing_dragged = true
		if _timing_dragged:
			var fps := _timing_project.fps
			for i in _timing_frames.size():
				_timing_frames[i].duration = maxf(0.01 * fps, _timing_original[i] + roundf(dx) * 0.01 * fps)
			_show_timing_feedback(fps)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed:
		var project := _timing_project
		_timing_project = null
		if _timing_dragged:
			var final_durations: Array[float] = []
			for i in _timing_frames.size():
				final_durations.append(_timing_frames[i].duration)
				_timing_frames[i].duration = _timing_original[i]
			project.undo_redo.create_action("Change Frame Duration")
			for i in _timing_frames.size():
				project.undo_redo.add_do_property(_timing_frames[i], "duration", final_durations[i])
				project.undo_redo.add_undo_property(_timing_frames[i], "duration", _timing_original[i])
			project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
			project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
			project.undo_redo.commit_action()
			_hide_timing_feedback()
			_update_tooltip()
		elif get_global_rect().has_point(get_global_mouse_position()):
			_open_context_menu()
		_timing_frames.clear()
		_timing_original.clear()
		_timing_target = null
		get_viewport().set_input_as_handled()


## Draw above the timeline's clipping containers, in viewport coordinates.
func _show_timing_feedback(fps: float) -> void:
	if not is_instance_valid(_timing_overlay):
		_timing_overlay = CanvasLayer.new()
		_timing_overlay.layer = 100
		add_child(_timing_overlay)
		_timing_panel = PanelContainer.new()
		_timing_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style := StyleBoxFlat.new()
		style.bg_color = Color(0.09, 0.10, 0.13, 0.98)
		style.border_color = Color(0.52, 0.72, 0.95)
		style.set_border_width_all(1)
		style.set_corner_radius_all(5)
		style.content_margin_left = 12
		style.content_margin_right = 12
		style.content_margin_top = 7
		style.content_margin_bottom = 7
		_timing_panel.add_theme_stylebox_override(&"panel", style)
		_timing_overlay.add_child(_timing_panel)
		_timing_label = Label.new()
		_timing_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_timing_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_timing_label.add_theme_font_size_override(&"font_size", 20)
		_timing_label.add_theme_color_override(&"font_color", Color.WHITE)
		_timing_panel.add_child(_timing_label)
	var multiplier := _timing_target.duration
	var old_multiplier := _timing_original[_timing_frames.find(_timing_target)]
	var header := "%.2fx  →  %.2fx" % [old_multiplier, multiplier]
	if _timing_frames.size() > 1:
		header += "  (%d frames)" % _timing_frames.size()
	_timing_label.text = "%s\n%.0f ms" % [header, multiplier / fps * 1000.0]
	_timing_panel.reset_size()
	var panel_size := _timing_panel.get_combined_minimum_size()
	var viewport_rect := get_viewport().get_visible_rect()
	var mouse := get_viewport().get_mouse_position()
	var pos := mouse + Vector2(16, -panel_size.y - 12)
	if pos.y < viewport_rect.position.y + 4:
		pos.y = mouse.y + 20
	pos.x = clampf(pos.x, viewport_rect.position.x + 4, maxf(viewport_rect.position.x + 4, viewport_rect.end.x - panel_size.x - 4))
	pos.y = clampf(pos.y, viewport_rect.position.y + 4, maxf(viewport_rect.position.y + 4, viewport_rect.end.y - panel_size.y - 4))
	_timing_panel.position = pos


func _hide_timing_feedback() -> void:
	if is_instance_valid(_timing_overlay):
		_timing_overlay.hide()
		_timing_overlay.queue_free()
	_timing_overlay = null
	_timing_panel = null
	_timing_label = null


func _update_tooltip() -> void:
	var frame_class := Global.current_project.frames[frame]
	var duration := frame_class.duration
	var duration_sec := frame_class.get_duration_in_seconds(Global.current_project.fps)
	var duration_str := str(duration_sec)
	if "." in duration_str:  # If its a decimal value
		duration_str = "%.2f" % duration_sec  # Up to 2 decimal places
	tooltip_text = "%s: %sx (%s sec)" % [tr("Duration"), str(duration), duration_str]
	if frame_class.playback_ignored:
		tooltip_text += "\n再生・書き出し対象外"


func _button_pressed() -> void:
	if Input.is_action_just_released(&"left_mouse") or Input.is_action_just_released(&"ui_accept"):
		Global.transform_content_confirmed.emit()
		Global.animation_timeline.select_frame_range_source()
		var prev_curr_frame := Global.current_project.current_frame
		if Input.is_action_pressed("shift"):
			var frame_diff_sign := signi(frame - prev_curr_frame)
			if frame_diff_sign == 0:
				frame_diff_sign = 1
			for i in range(prev_curr_frame, frame + frame_diff_sign, frame_diff_sign):
				for j in range(0, Global.current_project.layers.size()):
					var frame_layer := [i, j]
					if !Global.current_project.selected_cels.has(frame_layer):
						Global.current_project.selected_cels.append(frame_layer)
		elif Global.is_ctrl_or_cmd_pressed():
			for j in range(0, Global.current_project.layers.size()):
				var frame_layer := [frame, j]
				if !Global.current_project.selected_cels.has(frame_layer):
					Global.current_project.selected_cels.append(frame_layer)
		else:  # Aseprite: clicking a frame header selects its whole column.
			Global.current_project.selected_cels.clear()
			for layer_index in Global.current_project.layers.size():
				Global.current_project.selected_cels.append([frame, layer_index])

		Global.current_project.change_cel(frame, -1)

	elif Input.is_action_just_released("middle_mouse"):
		button_pressed = !button_pressed
		Global.animation_timeline.delete_frames(_get_frame_indices())
	else:  # An example of this would be Space
		button_pressed = !button_pressed


func _open_context_menu() -> void:
	if Global.current_project.frames.size() == 1:
		popup_menu.set_item_disabled(REMOVE, true)
		popup_menu.set_item_disabled(MOVE_LEFT, true)
		popup_menu.set_item_disabled(MOVE_RIGHT, true)
		popup_menu.set_item_disabled(REVERSE, true)
	else:
		popup_menu.set_item_disabled(REMOVE, false)
		popup_menu.set_item_disabled(REVERSE, _get_frame_indices().size() < 2)
		if frame > 0:
			popup_menu.set_item_disabled(MOVE_LEFT, false)
		if frame < Global.current_project.frames.size() - 1:
			popup_menu.set_item_disabled(MOVE_RIGHT, false)
	popup_menu.set_item_text(REVERSE, "反転")
	popup_menu.popup_on_parent(Rect2(get_global_mouse_position(), Vector2.ONE))


func _on_PopupMenu_id_pressed(id: int) -> void:
	var indices := _get_frame_indices()
	match id:
		PROPERTIES:
			frame_properties.frame_indices = indices
			frame_properties.popup_centered_clamped()
			Global.dialog_open(true)
		REMOVE:
			Global.animation_timeline.delete_frames(indices)
		CLONE:
			Global.animation_timeline.copy_frames(indices)
		MOVE_LEFT:
			Global.animation_timeline.move_frames(frame, -1)
		MOVE_RIGHT:
			Global.animation_timeline.move_frames(frame, 1)
		NEW_TAG:
			var current_tag_id := Global.current_project.animation_tags.size()
			tag_properties.show_dialog(Rect2i(), current_tag_id, false, indices)
		IMPORT_TAG:
			append_tag_dialog.prepare_and_show(frame)
		REVERSE:
			Global.animation_timeline.reverse_frames(indices)
		REVERSE_COPY:
			Global.animation_timeline.reverse_copy_frames(indices)
		CENTER:
			DrawingAlgos.center_frames(indices)


## Aseprite selects columns from the header interior; the current
## selection outline is the only move/copy handle.
func _is_drag_border(local_pos: Vector2) -> bool:
	var timeline := Global.animation_timeline
	if not timeline.is_frame_header_range(frame):
		return false
	var first: bool = not timeline.is_frame_header_range(frame - 1)
	var last: bool = not timeline.is_frame_header_range(frame + 1)
	return (
		local_pos.y <= HEADER_DRAG_BORDER
		or (first and local_pos.x <= HEADER_DRAG_BORDER)
		or (last and local_pos.x >= size.x - HEADER_DRAG_BORDER)
	)


func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	# Wheel over frame numbers scrubs the active frame instead of scrolling
	# the timeline horizontally. Elsewhere the usual scroll behavior remains.
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		accept_event()
		if not event.pressed:
			return
		var project := Global.current_project
		if not is_instance_valid(project) or project.frames.is_empty():
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			Global.animation_timeline.call("_on_NextFrame_pressed")
		else:
			Global.animation_timeline.call("_on_PreviousFrame_pressed")
		return
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_begin_timing_drag()
		accept_event()
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if event.pressed and event.double_click:
		_toggle_playback_ignored()
		Global.animation_timeline.clear_drag_cel_range_preview()
		accept_event()
		return
	if event.pressed:
		_drag_started_on_selected_border = _is_drag_border(event.position)
		if not _drag_started_on_selected_border:
			Global.animation_timeline.update_drag_header_range_preview(false, frame, frame)
	elif not get_viewport().gui_is_dragging():
		Global.animation_timeline.clear_drag_cel_range_preview()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		Global.animation_timeline.clear_drag_cel_range_preview()


func _get_drag_data(_position: Vector2) -> Variant:
	if DisplayServer.is_touchscreen_available() and not button_pressed:
		return null
	if not _drag_started_on_selected_border and not DisplayServer.is_touchscreen_available():
		Global.animation_timeline.update_drag_header_range_preview(false, frame, frame)
		return ["FrameRange", frame]
	var button := Button.new()
	button.size = size
	button.theme = Global.control.theme
	button.text = text
	set_drag_preview(button)

	return ["Frame", _get_frame_indices()]


func _can_drop_data(pos: Vector2, data) -> bool:
	if typeof(data) != TYPE_ARRAY:
		Global.animation_timeline.drag_highlight.visible = false
		return false
	if data.is_empty():
		return false
	if data[0] == "FrameRange":
		Global.animation_timeline.drag_highlight.hide()
		Global.animation_timeline.update_drag_header_range_preview(false, int(data[1]), frame)
		return true
	if data[0] != "Frame":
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

	var is_copy := Global.is_ctrl_or_cmd_pressed() or Input.is_key_pressed(KEY_ALT)
	var drop_frames: PackedInt32Array = data[1]
	if drop_frames.is_empty():
		Global.animation_timeline.drag_highlight.visible = false
		return false
	# A copy may be dropped beside the original frame; a move may not.
	if not is_copy and drop_frames.has(frame):
		Global.animation_timeline.drag_highlight.visible = false
		return false
	var region: Rect2 = (
		_get_region_rect(-0.125, 0.125)
		if pos.x < size.x / 2.0
		else _get_region_rect(0.875, 1.125)
	)
	Global.animation_timeline.drag_highlight.global_position = region.position
	Global.animation_timeline.drag_highlight.size = region.size
	Global.animation_timeline.drag_highlight.visible = true
	return true


func _drop_data(_pos: Vector2, data) -> void:
	if data[0] == "FrameRange":
		Global.animation_timeline.commit_drag_header_range(false, int(data[1]), frame)
		return
	var drop_frames: PackedInt32Array = data[1]
	var project := Global.current_project
	# The frame header duplicates entire frames, including every layer's cel.
	if Global.is_ctrl_or_cmd_pressed() or Input.is_key_pressed(KEY_ALT):
		var insert_before := _get_region_rect(0, 0.5).has_point(get_global_mouse_position())
		var insertion_index := frame if insert_before else frame + 1
		Global.animation_timeline.drag_highlight.hide()
		Global.animation_timeline.copy_frames(drop_frames, insertion_index, true, null, true)
		return

	project.undo_redo.create_action("Change Frame Order")
	var to_frame: int
	if _get_region_rect(0, 0.5).has_point(get_global_mouse_position()):  # Left
		to_frame = frame
	else:  # Right
		to_frame = frame + 1
	for drop_frame in drop_frames:
		if drop_frame < frame:
			to_frame -= 1
	var to_frames := PackedInt32Array(range(to_frame, to_frame + drop_frames.size()))
	if drop_frames != to_frames:
		# Code to RECALCULATE tags due to frame movement
		var new_animation_tags := project.animation_tags.duplicate()
		# Loop through the tags to create new classes for them, so that they won't be the same
		# as Global.current_project.animation_tags's classes.
		# Needed for undo/redo to work properly.
		for i in new_animation_tags.size():
			new_animation_tags[i] = new_animation_tags[i].duplicate()
		for tag: AnimationTag in new_animation_tags:
			if tag.from - 1 in drop_frames:  # check if the calculation is needed
				# move tag if all it's frames are moved
				if tag.frames_array().all(func(element): return element in drop_frames):
					tag.from += to_frames[0] - drop_frames[0]
					tag.to += to_frames[0] - drop_frames[0]
					continue
			var new_from := tag.from
			var new_to := tag.to
			for i in drop_frames:  # calculation of new tag positions (frames are taken away)
				if tag.has_frame(i):
					new_to -= 1
				elif i < tag.to - 1:
					new_from -= 1
					new_to -= 1
			tag.from = new_from
			tag.to = new_to
			# calculation of new tag positions (frames are added back)
			for i in to_frames:
				if tag.has_frame(i) or i == tag.to:
					tag.to += 1
				elif i < tag.from - 1:
					tag.from += 1
					tag.to += 1
		project.undo_redo.add_do_property(project, "animation_tags", new_animation_tags)
		project.undo_redo.add_undo_property(project, "animation_tags", project.animation_tags)
	project.undo_redo.add_do_method(project.move_frames.bind(drop_frames, to_frames))
	project.undo_redo.add_undo_method(project.move_frames.bind(to_frames, drop_frames))

	if project.current_frame in drop_frames:
		project.undo_redo.add_do_method(project.change_cel.bind(frame))
	else:
		project.undo_redo.add_do_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func _get_region_rect(x_begin: float, x_end: float) -> Rect2:
	var rect := get_global_rect()
	rect.position.x += rect.size.x * x_begin
	rect.size.x *= x_end - x_begin
	return rect


func _get_frame_indices() -> PackedInt32Array:
	var indices := []
	for cel in Global.current_project.selected_cels:
		var f: int = cel[0]
		if not f in indices:
			indices.append(f)
	indices.sort()
	if not frame in indices:
		indices = [frame]
	return indices
