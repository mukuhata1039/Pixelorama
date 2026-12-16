extends Panel

## Emitted when the animation starts playing.
signal animation_started(forward: bool)
## Emitted when the animation reaches the final frame and is not looping,
## or if the animation is manually paused.
## Note: This signal is not emitted if the animation is looping.
signal animation_finished
## Emitted when the animation loops, meaning when it reaches the final frame
## and the animation keeps playing.
signal animation_looped

enum LoopType { NO, CYCLE, PINGPONG }
enum RangeSelectionSource { CELLS, LAYERS, FRAMES }

const FRAME_BUTTON_TSCN := preload("res://src/UI/Timeline/FrameButton.tscn")
const ANIMATION_TAG_TSCN := preload("res://src/UI/Timeline/AnimationTagUI.tscn")
## Do not let [member min_cel_size] go below 22, as this is the size of the layer icons.
const CEL_MIN_SIZE_HARD_LIMIT := 22
const CEL_MIN_SIZE_OFFSET := 15
const COMPACT_CEL_SIZE := 20
const CEL_DROP_HIGHLIGHT_COLOR := Color(0.0, 0.741176, 1.0, 0.501961)
const ACTIVE_GUIDE_COLOR := Color("688ea4")
const RANGE_OUTLINE_COLOR := Color("d1c275")

## Aseprite's range outline includes a row/column header only when the
## selection was started by clicking a layer/frame header.
var range_selection_source := RangeSelectionSource.CELLS
var _layer_clipboard: Array[Dictionary] = []
var _layer_clipboard_frames := 0
var _layer_clipboard_project_id := 0
var _layer_clipboard_active := false
var _layer_clipboard_format := Image.FORMAT_RGBA8
var _layer_clipboard_indexed := false
## Blue guides follow the selected rows/columns for a cel-rectangle range.
## Header-originated row/column selection highlights only that axis and the
## current frame/layer on the other axis, as shown in Aseprite's timeline.
var range_guide_layers: Dictionary[int, bool] = {}
var range_guide_frames: Dictionary[int, bool] = {}
## Preview selection remains separate from Project.selected_cels until drop.
## Aseprite recalculates its range during mouse movement; we use the
## same live display behavior without committing a range until release.
var drag_range_preview_active := false
var drag_range_preview_origin := Vector2i(-1, -1)
var drag_range_preview_target := Vector2i(-1, -1)
## Header drags use the same preview engine as cel-range drags, with an
## independent selection-source type for row/column-only highlighting.
var drag_range_preview_source := RangeSelectionSource.CELLS
var drag_range_preview_additive := false
var drag_range_preview_cels: Array = []
## Fast membership tests are important while a large rectangle changes.
var drag_range_preview_lookup: Dictionary[Vector2i, bool] = {}
## Snapshot of the last drawn timeline state. During playback, most of the
## timeline is unchanged; only update cells in changed frame/layer guides.
var _rendered_selected_cels: Dictionary[Vector2i, bool] = {}
var _rendered_guide_frames: Dictionary[int, bool] = {}
var _rendered_guide_layers: Dictionary[int, bool] = {}
var _rendered_selected_rows: Dictionary[int, bool] = {}
var _rendered_selected_columns: Dictionary[int, bool] = {}
var _rendered_project: Project
var _rendered_frame_count := -1
var _rendered_layer_count := -1
var _timeline_selection_cache_valid := false
## Ctrl+Shift+F9 in debug builds runs an automatic old/new timeline A/B test.
## The measured canvas regression was reverted; both modes batch-recreate textures.
const BENCHMARK_WARMUP_USEC = 1_500_000
const BENCHMARK_SAMPLE_USEC = 5_000_000
var benchmark_baseline_mode := false
var benchmark_recording := false
var _benchmark_active := false
var _benchmark_stage := 0
var _benchmark_stage_started_us := 0
var _benchmark_project: Project
var _benchmark_results: Array[Dictionary] = []
var _benchmark_process_ms_sum := 0.0
var _benchmark_process_samples := 0
var _benchmark_timeline_us := 0
var _benchmark_timeline_samples := 0
var _benchmark_canvas_us := 0
var _benchmark_canvas_samples := 0
var _benchmark_canvas_prepare_us := 0
var _benchmark_canvas_texture_us := 0
var _benchmark_canvas_metadata_us := 0
var _benchmark_playback_ticks := 0
var _benchmark_cache_hit_draw_us := 0
var _benchmark_cache_miss_draw_us := 0
var _benchmark_cache_hit_draws := 0
var _benchmark_cache_miss_draws := 0
var _benchmark_cache_hit_peak_us := 0
var _benchmark_cache_miss_peak_us := 0
var _benchmark_process_peak_ms := 0.0
var is_animation_running := false
var animation_loop := LoopType.CYCLE
var animation_forward := true
var first_frame := 0
## Keeps track of the frame idx that is "supposed" to be currently shown frame in the animation.
var animation_canon_frame: int = 0
var last_frame := 0
var is_mouse_hover := false
var cel_size := 36:
	set = _cel_size_changed
var compact_timeline := false
var normal_cel_size := 36
var _changing_compact_mode := false
var min_cel_size := 36:
	set(value):
		var lower_limit := COMPACT_CEL_SIZE if compact_timeline else CEL_MIN_SIZE_HARD_LIMIT
		min_cel_size = clampi(value, lower_limit, max_cel_size)
		if is_instance_valid(cel_size_slider):
			cel_size_slider.min_value = min_cel_size
var max_cel_size := 144
var past_above_canvas := true
var future_above_canvas := true
var global_layer_visibility := true
var global_layer_lock := false
var global_layer_expand := true
var _layer_hand_dragging := false
var _layer_hand_cursor_target: Control
var _layer_hand_previous_cursor := Control.CURSOR_ARROW
const LAYER_HAND_CURSOR := preload("res://assets/graphics/tools/cursors/pan.png")
var _layer_hand_scroll_position := 0.0

@onready var animation_timer := $AnimationTimer as Timer
@onready var tag_spacer := %TagSpacer as Control
@onready var layer_settings_container := %LayerSettingsContainer as VBoxContainer
@onready var layer_container := %LayerContainer as VBoxContainer
@onready var layer_vbox := %LayerVBox as VBoxContainer  ## Contains the layer buttons.
@onready var frame_hbox := %FrameHBox as HBoxContainer  ## Contains the frame buttons.
@onready var playback_range_scroll := %PlaybackRangeScroll as ScrollContainer
@onready var playback_range_spacer := %PlaybackRangeSpacer as Control
@onready var playback_range_bar := %PlaybackRangeBar as Control
@onready var playback_range_enabled_box := %PlaybackRangeEnabled as CheckBox
@onready var playback_range_start_spin := %PlaybackRangeStart as SpinBox
@onready var playback_range_end_spin := %PlaybackRangeEnd as SpinBox
## Contains HBoxContainers, which contain cel buttons.
@onready var cel_vbox := %CelVBox as VBoxContainer
@onready var layer_header_container := %LayerHeaderContainer as HBoxContainer
@onready var add_layer_list := %AddLayerList as MenuButton
@onready var remove_layer := %RemoveLayer as Button
@onready var move_up_layer := %MoveUpLayer as Button
@onready var move_down_layer := %MoveDownLayer as Button
@onready var merge_down_layer := %MergeDownLayer as Button
@onready var keyframe_timeline_button := %KeyframeTimelineButton as Button
@onready var blend_modes_button := %BlendModes as OptionButton
@onready var opacity_slider := %OpacitySlider as ValueSlider
@onready var clear_visibility_references_button := %ClearVisibilityReferencesButton as Button
@onready var clear_anywhere_clip_references_button := %ClearAnywhereClipReferencesButton as Button
@onready var opacity_keyframe_button := %OpacityKeyframeButton as TextureButton
@onready var frame_scroll_container := %FrameScrollContainer as Control
@onready var timeline_scroll := %TimelineScroll as ScrollContainer
@onready var frame_scroll_bar := %FrameScrollBar as HScrollBar
@onready var tag_scroll_container := %TagScroll as ScrollContainer
@onready var tag_container: Control = %TagContainer
@onready var layer_frame_h_split := %LayerFrameHSplit as HSplitContainer
@onready var layer_frame_header_h_split := %LayerFrameHeaderHSplit as HSplitContainer
@onready var keyframe_timeline := %KeyframeTimeline as KeyframeTimeline
@onready var delete_frame := %DeleteFrame as Button
@onready var move_frame_left := %MoveFrameLeft as Button
@onready var move_frame_right := %MoveFrameRight as Button
@onready var play_backwards := %PlayBackwards as Button
@onready var play_forward := %PlayForward as Button
@onready var fps_spinbox := %FPSValue as ValueSlider
@onready var onion_skinning_button := %OnionSkinning as BaseButton
@onready var cel_size_slider := %CelSizeSlider as ValueSlider
@onready var loop_animation_button := %LoopAnim as BaseButton
@onready var timeline_settings := $TimelineSettings as Popup
@onready var new_tile_map_layer_dialog := $NewTileMapLayerDialog as ConfirmationDialog
@onready var drag_highlight := $DragHighlight as ColorRect
@onready var selection_drag_highlight := $SelectionDragHighlight as ColorRect


func _ready() -> void:
	clear_visibility_references_button.draw.connect(_draw_clear_visibility_references_icon)
	clear_anywhere_clip_references_button.draw.connect(_draw_clear_anywhere_clip_references_icon)
	var layer_properties_dialog := Global.control.find_child("LayerProperties")
	layer_properties_dialog.layer_property_changed.connect(_update_layer_settings_ui)
	layer_container.custom_minimum_size.x = layer_settings_container.size.x + 12
	layer_header_container.custom_minimum_size.x = layer_container.custom_minimum_size.x
	var loaded_cel_size: int = Global.config_cache.get_value("timeline", "cel_size", 40)
	min_cel_size = get_tree().current_scene.theme.default_font_size + CEL_MIN_SIZE_OFFSET
	cel_size_slider.max_value = max_cel_size
	cel_size = loaded_cel_size
	normal_cel_size = cel_size
	var compact_enabled: bool = Global.config_cache.get_value("timeline", "compact", false)
	%CompactTimeline.set_pressed_no_signal(compact_enabled)
	if compact_enabled:
		_on_compact_timeline_toggled(true)
	add_layer_list.get_popup().id_pressed.connect(on_add_layer_list_id_pressed)
	frame_scroll_bar.value_changed.connect(_frame_scroll_changed)
	playback_range_enabled_box.toggled.connect(_on_playback_range_enabled_toggled)
	playback_range_start_spin.value_changed.connect(_on_playback_range_start_changed)
	playback_range_end_spin.value_changed.connect(_on_playback_range_end_changed)
	frame_hbox.resized.connect(_refresh_playback_range_geometry)
	_refresh_playback_range_controls()
	animation_timer.wait_time = 1 / Global.current_project.fps
	fps_spinbox.value = Global.current_project.fps
	_fill_blend_modes_option_button()
	# Config loading.
	layer_frame_h_split.split_offset = Global.config_cache.get_value("timeline", "layer_size", 0)
	layer_frame_header_h_split.split_offset = layer_frame_h_split.split_offset
	var past_rate = Global.config_cache.get_value(
		"timeline", "past_rate", Global.onion_skinning_past_rate
	)
	var future_rate = Global.config_cache.get_value(
		"timeline", "future_rate", Global.onion_skinning_future_rate
	)
	var blue_red = Global.config_cache.get_value(
		"timeline", "blue_red", Global.onion_skinning_blue_red
	)
	var past_above = Global.config_cache.get_value(
		"timeline", "past_above_canvas", past_above_canvas
	)
	var future_above = Global.config_cache.get_value(
		"timeline", "future_above_canvas", future_above_canvas
	)
	var onion_skinning_opacity = Global.config_cache.get_value(
		"timeline", "onion_skinning_opacity", 0.6
	)
	%OnionSkinningOpacity.value = onion_skinning_opacity * 100.0
	%PastOnionSkinning.value = past_rate
	%FutureOnionSkinning.value = future_rate
	%BlueRedMode.button_pressed = blue_red
	Global.onion_skinning_current_layer_only = bool(
		Global.config_cache.get_value("timeline", "onion_current_layer_only", false)
	)
	%OnionCurrentLayerOnly.set_pressed_no_signal(Global.onion_skinning_current_layer_only)
	%PastPlacement.select(0 if past_above else 1)
	%FuturePlacement.select(0 if future_above else 1)
	# Emit signals that were supposed to be emitted.
	%PastPlacement.item_selected.emit(0 if past_above else 1)
	%FuturePlacement.item_selected.emit(0 if future_above else 1)
	Global.project_about_to_switch.connect(_on_project_about_to_switch)
	Global.project_switched.connect(_on_project_switched)
	Global.cel_switched.connect(_cel_switched)
	Themes.theme_switched.connect(_refresh_timeline_selection_appearance)
	# The drag rectangle is an outline, not a translucent blue fill. The
	# ColorRect supplies its geometry while its draw signal paints the edge.
	selection_drag_highlight.color = Color.TRANSPARENT
	selection_drag_highlight.draw.connect(_draw_selection_drag_outline)
	selection_drag_highlight.visibility_changed.connect(_on_selection_drag_preview_visibility_changed)
	# Makes sure that the frame and tag scroll bars are in the right place:
	layer_vbox.emit_signal.call_deferred("resized")
	drag_highlight.visibility_changed.connect(clear_highlight)
	await get_tree().process_frame
	var layer := Global.current_project.layers[Global.current_project.current_layer]
	layer.keyframe_set.connect(_on_layer_keyframe_changed)
	layer.keyframe_unset.connect(_on_layer_keyframe_changed)


## Select Aseprite move/copy cursors for timeline cels, layer headers and frame headers.
## The complete cursor skin is installed once, application-wide, by Main.gd.
## This script only changes the selected shape and active drag mode.
var _previous_timeline_drag_mode := -1


func _process(_delta: float) -> void:
	if _layer_hand_dragging and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_layer_hand_dragging = false
	if _benchmark_active:
		_advance_animation_benchmark()
	var copy_modifier: bool = Global.is_ctrl_or_cmd_pressed() or Input.is_key_pressed(KEY_ALT)
	var hovered: Control = get_viewport().gui_get_hovered_control()
	var hand_cursor_active := _update_layer_hand_cursor(hovered)
	if not hand_cursor_active and is_instance_valid(hovered) and is_ancestor_of(hovered):
		var target: Control = hovered
		while is_instance_valid(target) and target != self:
			var desired_shape := Control.CURSOR_ARROW
			if target.has_method("_timeline_drag_cursor"):
				desired_shape = int(target.call("_timeline_drag_cursor", target.get_local_mouse_position()))
			elif target is Button and target.has_method("_get_layer_indices") and target.has_method("_is_drag_border"):
				if bool(target.call("_is_drag_border", target.get_local_mouse_position())):
					desired_shape = Control.CURSOR_CAN_DROP if copy_modifier else Control.CURSOR_MOVE
			else:
				target = target.get_parent() as Control
				continue
			if target.mouse_default_cursor_shape != desired_shape:
				target.mouse_default_cursor_shape = desired_shape
				get_viewport().update_mouse_cursor_state()
			break

	var drag_data: Variant = null
	if get_viewport().gui_is_dragging():
		drag_data = get_viewport().gui_get_drag_data()
	var dragging_timeline_content := false
	if drag_data is Array:
		var drag_array: Array = drag_data
		dragging_timeline_content = (
			not drag_array.is_empty() and drag_array[0] in ["Cel", "Layer", "Frame"]
		)
	var next_mode := -1
	if dragging_timeline_content:
		next_mode = 2 if copy_modifier else 1
	elif drag_data is Array and not drag_data.is_empty() and drag_data[0] in ["CelRectangle", "FrameRange", "LayerRange"]:
		next_mode = 0
	# Godot already evaluates drop targets on mouse motion. Only reevaluate
	# here when the move/copy modifier changes while the pointer is stationary.
	var drag_mode_changed := next_mode != _previous_timeline_drag_mode
	_previous_timeline_drag_mode = next_mode
	if drag_mode_changed and drag_data is Array and not drag_data.is_empty() and drag_data[0] == "Frame":
		var target: Control = hovered
		while is_instance_valid(target) and target != self:
			if target.has_method("_insertion_boundary"):
				target.call("_can_drop_data", target.get_local_mouse_position(), drag_data)
				break
			target = target.get_parent() as Control
	if is_instance_valid(Global.control) and Global.control.has_method(
		"set_timeline_cel_drag_cursor"
	):
		Global.control.call("set_timeline_cel_drag_cursor", next_mode)


## Diagnostic benchmark uses the same open project and playback state for
## both phases. It does not measure total Windows CPU/GPU utilization.
func _begin_animation_benchmark() -> void:
	if _benchmark_active:
		return
	if not is_animation_running:
		OS.alert("Start animation playback, then press Ctrl+Shift+F9 again.", "Animation benchmark")
		return
	_benchmark_project = Global.current_project
	_benchmark_results.clear()
	_benchmark_stage = 0
	_benchmark_active = true
	benchmark_recording = false
	benchmark_baseline_mode = true
	_benchmark_stage_started_us = Time.get_ticks_usec()
	Global.canvas.project_changed = true
	Global.canvas.queue_redraw()
	print("[AnimationBenchmark] Started: old/new timeline, same GPU upload; cache hit/miss timings recorded.")


func _reset_animation_benchmark_sample() -> void:
	_benchmark_process_ms_sum = 0.0
	_benchmark_process_samples = 0
	_benchmark_timeline_us = 0
	_benchmark_timeline_samples = 0
	_benchmark_canvas_us = 0
	_benchmark_canvas_samples = 0
	_benchmark_canvas_prepare_us = 0
	_benchmark_canvas_texture_us = 0
	_benchmark_canvas_metadata_us = 0
	_benchmark_playback_ticks = 0
	_benchmark_cache_hit_draw_us = 0
	_benchmark_cache_miss_draw_us = 0
	_benchmark_cache_hit_draws = 0
	_benchmark_cache_miss_draws = 0
	_benchmark_cache_hit_peak_us = 0
	_benchmark_cache_miss_peak_us = 0
	_benchmark_process_peak_ms = 0.0


func record_animation_benchmark_canvas(
	elapsed_us: int, prepare_us: int, texture_us: int, metadata_us: int, cache_outcome: int
) -> void:
	if benchmark_recording:
		_benchmark_canvas_us += elapsed_us
		_benchmark_canvas_prepare_us += prepare_us
		_benchmark_canvas_texture_us += texture_us
		_benchmark_canvas_metadata_us += metadata_us
		_benchmark_canvas_samples += 1
		if cache_outcome == 1:
			_benchmark_cache_hit_draw_us += elapsed_us
			_benchmark_cache_hit_draws += 1
			_benchmark_cache_hit_peak_us = maxi(_benchmark_cache_hit_peak_us, elapsed_us)
		elif cache_outcome == 2:
			_benchmark_cache_miss_draw_us += elapsed_us
			_benchmark_cache_miss_draws += 1
			_benchmark_cache_miss_peak_us = maxi(_benchmark_cache_miss_peak_us, elapsed_us)


func _advance_animation_benchmark() -> void:
	if not is_animation_running or Global.current_project != _benchmark_project:
		_benchmark_active = false
		benchmark_recording = false
		benchmark_baseline_mode = false
		print("[AnimationBenchmark] Canceled: animation stopped or project changed.")
		return
	var now := Time.get_ticks_usec()
	if _benchmark_stage == 1 or _benchmark_stage == 3:
		var frame_process_ms: float = (
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		)
		_benchmark_process_ms_sum += frame_process_ms
		_benchmark_process_peak_ms = maxf(_benchmark_process_peak_ms, frame_process_ms)
		_benchmark_process_samples += 1
	var elapsed := now - _benchmark_stage_started_us
	if _benchmark_stage % 2 == 0:
		if elapsed < BENCHMARK_WARMUP_USEC:
			return
		_benchmark_stage += 1
		_benchmark_stage_started_us = now
		_reset_animation_benchmark_sample()
		if not benchmark_baseline_mode:
			Global.canvas.reset_playback_cache_counters()
		benchmark_recording = true
		print("[AnimationBenchmark] Sampling ", "baseline" if benchmark_baseline_mode else "optimized", " ...")
		return
	if elapsed < BENCHMARK_SAMPLE_USEC:
		return
	benchmark_recording = false
	var result := {
		"label": "baseline" if benchmark_baseline_mode else "optimized",
		"process_ms": _benchmark_process_ms_sum / maxi(1, _benchmark_process_samples),
		"timeline_ms": float(_benchmark_timeline_us) / maxi(1, _benchmark_timeline_samples) / 1000.0,
		"canvas_ms": float(_benchmark_canvas_us) / maxi(1, _benchmark_canvas_samples) / 1000.0,
		"prepare_ms": float(_benchmark_canvas_prepare_us) / maxi(1, _benchmark_canvas_samples) / 1000.0,
		"upload_ms": float(_benchmark_canvas_texture_us) / maxi(1, _benchmark_canvas_samples) / 1000.0,
		"metadata_ms": float(_benchmark_canvas_metadata_us) / maxi(1, _benchmark_canvas_samples) / 1000.0,
		"timeline_calls": _benchmark_timeline_samples,
		"canvas_calls": _benchmark_canvas_samples,
		"ticks": _benchmark_playback_ticks,
		"process_peak_ms": _benchmark_process_peak_ms,
		"hit_draws": _benchmark_cache_hit_draws,
		"miss_draws": _benchmark_cache_miss_draws,
		"hit_ms": float(_benchmark_cache_hit_draw_us) / maxi(1, _benchmark_cache_hit_draws) / 1000.0,
		"miss_ms": float(_benchmark_cache_miss_draw_us) / maxi(1, _benchmark_cache_miss_draws) / 1000.0,
		"hit_peak_ms": float(_benchmark_cache_hit_peak_us) / 1000.0,
		"miss_peak_ms": float(_benchmark_cache_miss_peak_us) / 1000.0,
		"cache": Global.canvas.get_playback_frame_cache_stats(),
	}
	_benchmark_results.append(result)
	if _benchmark_stage == 1:
		_benchmark_stage = 2
		_benchmark_stage_started_us = now
		benchmark_baseline_mode = false
		Global.canvas.project_changed = true
		Global.canvas.queue_redraw()
		print("[AnimationBenchmark] Baseline done. Optimized warm-up ...")
		return

	_benchmark_active = false
	benchmark_baseline_mode = false
	var before: Dictionary = _benchmark_results[0]
	var after: Dictionary = _benchmark_results[1]
	var baseline_process := float(before["process_ms"])
	var optimized_process := float(after["process_ms"])
	var baseline_timeline := float(before["timeline_ms"])
	var optimized_timeline := float(after["timeline_ms"])
	var baseline_canvas := float(before["canvas_ms"])
	var optimized_canvas := float(after["canvas_ms"])
	var report := "Animation A/B benchmark (same project, 5 seconds per mode)\n"
	report += "Baseline = old timeline, uncached frame preparation\n"
	report += "Optimized = diff timeline + cached frame preparation\n"
	report += "Both use the same batch GPU texture upload.\n\n"
	report += "Godot CPU process/frame: %.3f -> %.3f ms (%.1f%% improvement)\n" % [
		baseline_process, optimized_process, _benchmark_reduction(baseline_process, optimized_process)
	]
	report += "Timeline switch: %.3f -> %.3f ms (%.1f%% improvement)\n" % [
		baseline_timeline, optimized_timeline, _benchmark_reduction(baseline_timeline, optimized_timeline)
	]
	report += "Canvas layer redraw: %.3f -> %.3f ms (%.1f%% improvement)\n" % [
		baseline_canvas, optimized_canvas, _benchmark_reduction(baseline_canvas, optimized_canvas)
	]
	report += "\nCanvas redraw breakdown (optimized, avg per draw):\n"
	report += "Image preparation/effects: %.3f ms\n" % float(after["prepare_ms"])
	report += "Texture array upload: %.3f ms\n" % float(after["upload_ms"])
	report += "Metadata texture: %.3f ms\n" % float(after["metadata_ms"])
	report += "Other canvas overhead: %.3f ms\n" % maxf(
		0.0,
		optimized_canvas - float(after["prepare_ms"]) - float(after["upload_ms"])
		- float(after["metadata_ms"])
	)
	var cache: Dictionary = after["cache"]
	report += "\nFrame image cache: %d hits / %d misses, %d stored (%.1f MiB)\n" % [
		int(cache["hits"]), int(cache["misses"]), int(cache["frames"]),
		float(cache["megabytes"])
	]
	report += "Image cache: %d evictions, %d invalidations during sample.\n" % [
		int(cache["evictions"]), int(cache["invalidations"])
	]
	report += "Hit draws: %d, avg %.2f ms, peak %.2f ms\n" % [
		int(after["hit_draws"]), float(after["hit_ms"]), float(after["hit_peak_ms"])
	]
	report += "Miss draws: %d, avg %.2f ms, peak %.2f ms\n" % [
		int(after["miss_draws"]), float(after["miss_ms"]), float(after["miss_peak_ms"])
	]
	report += "Process peak: %.2f -> %.2f ms\n" % [
		float(before["process_peak_ms"]), float(after["process_peak_ms"])
	]
	report += "First-time frames still need preparation.\n"
	report += "\nSamples: timeline %d/%d, canvas %d/%d, timer ticks %d/%d\n" % [
		int(before["timeline_calls"]), int(after["timeline_calls"]),
		int(before["canvas_calls"]), int(after["canvas_calls"]),
		int(before["ticks"]), int(after["ticks"])
	]
	report += "\nCPU timings only. Not a GPU utilization measurement."
	print("[AnimationBenchmark] ", report)
	OS.alert(report, "Pixelorama animation benchmark")


func _benchmark_reduction(before: float, after: float) -> float:
	if before <= 0.0:
		return 0.0
	return (before - after) / before * 100.0


func _exit_tree() -> void:
	_restore_layer_hand_cursor()
	if is_instance_valid(Global.control) and Global.control.has_method(
		"set_timeline_cel_drag_cursor"
	):
		Global.control.call("set_timeline_cel_drag_cursor", -1)


## Hide the previously committed yellow border while the movable drag
## outline is displayed. Otherwise the user sees two outlines at once.
## The existing cel fill and grid remain visible.
func _on_selection_drag_preview_visibility_changed() -> void:
	if not is_instance_valid(Global.current_project):
		return
	if not selection_drag_highlight.visible and drag_range_preview_active:
		# A canceled drag must restore the previous committed selection,
		# while a successful drop will show its newly committed range.
		clear_drag_cel_range_preview()
		return
	for cel_index in Global.current_project.selected_cels:
		var row_index: int = cel_vbox.get_child_count() - 1 - int(cel_index[1])
		if row_index < 0 or row_index >= cel_vbox.get_child_count():
			continue
		var row := cel_vbox.get_child(row_index)
		var frame_index: int = cel_index[0]
		if frame_index >= 0 and frame_index < row.get_child_count():
			row.get_child(frame_index).queue_redraw()


## Unlike a filled ColorRect this preview does not hide the cel grid,
## thumbnails or contents while a range is being dragged.
func _draw_selection_drag_outline() -> void:
	var rect_size := selection_drag_highlight.size
	if rect_size.x <= 1.0 or rect_size.y <= 1.0:
		return
	selection_drag_highlight.draw_rect(
		Rect2(Vector2(0.5, 0.5), rect_size - Vector2.ONE),
		RANGE_OUTLINE_COLOR,
		false,
		1.0,
		false
	)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_layer_hand_dragging = false
	if what == NOTIFICATION_DRAG_END:
		drag_highlight.hide()
		selection_drag_highlight.hide()
		# Also reset one-cel mouse-down previews when drag-and-drop was
		# canceled before a valid destination received _drop_data().
		clear_drag_cel_range_preview()
	elif what == NOTIFICATION_THEME_CHANGED or what == NOTIFICATION_TRANSLATION_CHANGED:
		await get_tree().process_frame
		min_cel_size = (
			COMPACT_CEL_SIZE
			if compact_timeline
			else get_tree().current_scene.theme.default_font_size + CEL_MIN_SIZE_OFFSET
		)
		if is_instance_valid(layer_settings_container):
			layer_container.custom_minimum_size.x = layer_settings_container.size.x + 12
			layer_header_container.custom_minimum_size.x = layer_container.custom_minimum_size.x


func clear_highlight() -> void:
	if not drag_highlight.visible:
		for connection: Dictionary in drag_highlight.draw.get_connections():
			var callable: Callable = connection.get("callable", null)
			if callable:
				drag_highlight.draw.disconnect(callable)
		await get_tree().process_frame
		drag_highlight.queue_redraw()


## Draw an opaque insertion bar, clipped horizontally to the visible timeline.
func _show_insertion_bar(button: Control, before: bool, color: Color, full_column: bool) -> void:
	_clear_drop_preview_draw_connections()
	var rect := button.get_global_rect()
	var x := rect.position.x if before else rect.end.x
	var neighbor_index := button.get_index() + (-1 if before else 1)
	if neighbor_index >= 0 and neighbor_index < button.get_parent().get_child_count():
		var neighbor := button.get_parent().get_child(neighbor_index) as Control
		if is_instance_valid(neighbor):
			var neighbor_rect := neighbor.get_global_rect()
			x = (x + (neighbor_rect.end.x if before else neighbor_rect.position.x)) * 0.5
	var bottom := rect.end.y
	if full_column:
		bottom = maxf(bottom, timeline_scroll.get_global_rect().end.y)
	var visible := frame_scroll_container.get_global_rect()
	var left := maxf(x - 2.5, visible.position.x)
	var right := minf(x + 2.5, visible.end.x)
	if right <= left:
		drag_highlight.hide()
		return
	var line_position := Vector2(left, rect.position.y)
	var line_size := Vector2(right - left, bottom - rect.position.y)
	if (
		drag_highlight.visible
		and drag_highlight.color == color
		and drag_highlight.global_position == line_position
		and drag_highlight.size == line_size
	):
		return
	drag_highlight.color = color
	drag_highlight.global_position = line_position
	drag_highlight.size = line_size
	drag_highlight.show()
	drag_highlight.queue_redraw()


func show_frame_insertion(button: Control, before: bool, copying: bool) -> void:
	_show_insertion_bar(button, before, Color("52d9ff") if copying else Color("ffd052"), true)


func show_cel_insertion(button: Control, before: bool) -> void:
	_show_insertion_bar(button, before, Color("ffd052"), false)


## Manages frame highlighting during drag and drop.
func set_frames_highlight(frame_indices: Array, offset: int) -> void:
	_clear_drop_preview_draw_connections()
	drag_highlight.color = CEL_DROP_HIGHLIGHT_COLOR
	drag_highlight.draw.connect(_draw_highlight_frames.bind(frame_indices, offset))
	drag_highlight.queue_redraw()


## Draws frame highlighting during drag and drop.
func _draw_highlight_frames(frame_indices: Array, offset: int) -> void:
	for frame in frame_indices:
		var frame_drop: int = frame + offset
		if frame_drop < frame_hbox.get_child_count() and frame_drop >= 0:
			var frame_button: BaseButton = frame_hbox.get_child(frame_drop)
			var frame_rect: Rect2i = frame_button.get_global_rect()
			frame_rect.position -= Vector2i(drag_highlight.global_position)
			drag_highlight.draw_rect(frame_rect, drag_highlight.color)


## Manages cel highlighting during drag and drop.
func set_cels_highlight(cel_coords: Array, offset: Vector2i) -> void:
	_clear_drop_preview_draw_connections()
	# Keep the overlay background transparent and draw only destination cels.
	drag_highlight.color = Color.TRANSPARENT
	drag_highlight.draw.connect(_draw_highlight_cels.bind(cel_coords, offset))
	drag_highlight.queue_redraw()


## Preview target positions that do not have cel buttons yet.
func set_virtual_cels_highlight(destinations: Array) -> void:
	_clear_drop_preview_draw_connections()
	drag_highlight.color = Color.TRANSPARENT
	drag_highlight.draw.connect(_draw_virtual_cels.bind(destinations))
	drag_highlight.queue_redraw()


func _draw_virtual_cels(destinations: Array) -> void:
	var visible_rect := frame_scroll_container.get_global_rect().intersection(
		timeline_scroll.get_global_rect()
	)
	var row_count := cel_vbox.get_child_count()
	for target: Vector2i in destinations:
		var row_index := row_count - 1 - target.y
		if row_index < 0 or row_index >= row_count:
			continue
		var row := cel_vbox.get_child(row_index) as HBoxContainer
		if not is_instance_valid(row) or not row.visible or row.get_child_count() == 0:
			continue
		var first_button := row.get_child(0) as Control
		var preview_rect := Rect2(
			first_button.global_position + Vector2(target.x * first_button.size.x, 0),
			first_button.size
		)
		preview_rect = preview_rect.intersection(visible_rect)
		if preview_rect.has_area():
			preview_rect.position -= drag_highlight.global_position
			drag_highlight.draw_rect(preview_rect, CEL_DROP_HIGHLIGHT_COLOR)


func _clear_drop_preview_draw_connections() -> void:
	for connection: Dictionary in drag_highlight.draw.get_connections():
		var callback: Callable = connection.get("callable", Callable())
		if callback.is_valid():
			drag_highlight.draw.disconnect(callback)


## Draws cel highlighting during drag and drop.
func _draw_highlight_cels(cel_coords: Array, offset: Vector2i) -> void:
	var columns := {}
	for coord in cel_coords:
		var column: int = coord[0] + offset.x
		if column >= 0 and column < frame_hbox.get_child_count():
			columns[column] = true
	for column in columns:
		var header := frame_hbox.get_child(column) as Control
		var bounds := drag_highlight.get_global_rect()
		var rect := Rect2(Vector2(header.global_position.x, bounds.position.y), Vector2(header.size.x, bounds.size.y))
		rect = rect.intersection(bounds)
		rect.position -= drag_highlight.global_position
		drag_highlight.draw_rect(rect, Color(0.45, 0.75, 1.0, 0.13))
	for cel in cel_coords:  # Press selected buttons
		var frame: int = cel[0] + offset.x
		var layer: int = cel[1] + offset.y
		var cel_vbox_child_count: int = cel_vbox.get_child_count()
		if layer < cel_vbox_child_count and layer >= 0:
			var cel_hbox: Container = cel_vbox.get_child(cel_vbox_child_count - 1 - layer)
			if frame < cel_hbox.get_child_count() and frame >= 0:
				var cel_button: BaseButton = cel_hbox.get_child(frame)
				var cel_rect: Rect2i = cel_button.get_global_rect()
				cel_rect.position -= Vector2i(drag_highlight.global_position)
				drag_highlight.draw_rect(cel_rect, CEL_DROP_HIGHLIGHT_COLOR)


## Use the existing canvas pan image for the hovered layer control only.
func _update_layer_hand_cursor(hovered: Control) -> bool:
	var area := layer_container.get_global_rect().intersection(timeline_scroll.get_global_rect())
	var focus := get_viewport().gui_get_focus_owner()
	var active := (
		is_visible_in_tree() and Global.can_draw
		and Input.is_key_pressed(KEY_SPACE)
		and not Input.is_key_pressed(KEY_ALT)
		and not Input.is_key_pressed(KEY_CTRL)
		and not Input.is_key_pressed(KEY_SHIFT)
		and not Input.is_key_pressed(KEY_META)
		and not (focus is LineEdit or focus is TextEdit or focus is SpinBox)
		and not get_viewport().gui_is_dragging()
		and area.has_point(get_global_mouse_position())
		and is_instance_valid(hovered) and is_ancestor_of(hovered)
	)
	if not active:
		_restore_layer_hand_cursor()
		return false
	if _layer_hand_cursor_target != hovered:
		_restore_layer_hand_cursor()
		_layer_hand_cursor_target = hovered
		_layer_hand_previous_cursor = hovered.mouse_default_cursor_shape
		# Help is a dedicated shape not used by the timeline drag cursor skin.
		Input.set_custom_mouse_cursor(LAYER_HAND_CURSOR, Input.CURSOR_HELP, Vector2(11, 11))
		hovered.mouse_default_cursor_shape = Control.CURSOR_HELP
		get_viewport().update_mouse_cursor_state()
	return true


func _restore_layer_hand_cursor() -> void:
	if is_instance_valid(_layer_hand_cursor_target):
		_layer_hand_cursor_target.mouse_default_cursor_shape = _layer_hand_previous_cursor
		get_viewport().update_mouse_cursor_state()
	_layer_hand_cursor_target = null


## Grab-scroll the layer list without starting layer selection or reordering.
func _handle_layer_hand_scroll(event: InputEvent) -> bool:
	if _layer_hand_dragging:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if not event.pressed:
				_layer_hand_dragging = false
			return true
		if event is InputEventMouseMotion:
			if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
				_layer_hand_dragging = false
				return false
			if Input.is_key_pressed(KEY_SPACE):
				var bar := timeline_scroll.get_v_scroll_bar()
				_layer_hand_scroll_position = clampf(
					_layer_hand_scroll_position - event.relative.y,
					bar.min_value, maxf(bar.min_value, bar.max_value - bar.page)
				)
				timeline_scroll.scroll_vertical = roundi(_layer_hand_scroll_position)
			return true
	if not is_visible_in_tree() or not Global.can_draw:
		return false
	if not (event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed):
		return false
	if not Input.is_key_pressed(KEY_SPACE) or event.ctrl_pressed or event.alt_pressed or event.shift_pressed or event.meta_pressed:
		return false
	if get_viewport().gui_is_dragging():
		return false
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or focus is SpinBox:
		return false
	var area := layer_container.get_global_rect().intersection(timeline_scroll.get_global_rect())
	if not area.has_point(get_global_mouse_position()):
		return false
	_layer_hand_dragging = true
	_layer_hand_scroll_position = float(timeline_scroll.scroll_vertical)
	return true


func _input(event: InputEvent) -> void:
	if _handle_layer_hand_scroll(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and Global.can_draw:
		var focus := get_viewport().gui_get_focus_owner()
		if not (focus is LineEdit or focus is TextEdit or focus is SpinBox):
			if event.is_action_pressed(&"copy", false, true) and try_copy_layers():
				get_viewport().set_input_as_handled()
				return
			if event.is_action_pressed(&"paste", false, true) and try_paste_layers():
				get_viewport().set_input_as_handled()
				return
	if event is InputEventKey and event.is_action_pressed(&"duplicate_selected_frames", false, true):
		var focus := get_viewport().gui_get_focus_owner()
		if not (focus is LineEdit or focus is TextEdit or focus is SpinBox):
			if range_selection_source == RangeSelectionSource.LAYERS and is_visible_in_tree():
				get_viewport().set_input_as_handled()
				duplicate_selected_layers_below()
				return
			if range_selection_source == RangeSelectionSource.FRAMES and is_visible_in_tree():
				var indices := []
				var selected_project := Global.current_project
				for coord in selected_project.selected_cels:
					var f: int = coord[0]
					if f >= 0 and f < selected_project.frames.size() and not indices.has(f):
						if is_frame_header_range(f):
							indices.append(f)
				if not indices.is_empty():
					indices.sort()
					get_viewport().set_input_as_handled()
					copy_frames(indices, -1, true)
					return
	if OS.is_debug_build() and event is InputEventKey:
		var key_event := event as InputEventKey
		if (
			key_event.pressed and not key_event.echo and key_event.keycode == KEY_F9
			and key_event.ctrl_pressed and key_event.shift_pressed
		):
			_begin_animation_benchmark()
			get_viewport().set_input_as_handled()
			return
	var project := Global.current_project
	if event.is_action_pressed(&"go_to_previous_layer"):
		Global.transform_content_confirmed.emit()
		project.selected_cels.clear()
		if project.current_layer > 0:
			project.change_cel(-1, project.current_layer - 1)
		else:
			project.change_cel(-1, project.layers.size() - 1)
	elif event.is_action_pressed(&"go_to_next_layer"):
		Global.transform_content_confirmed.emit()
		project.selected_cels.clear()
		if project.current_layer < project.layers.size() - 1:
			project.change_cel(-1, project.current_layer + 1)
		else:
			project.change_cel(-1, 0)
	elif event.is_action_pressed(&"go_to_next_frame_with_same_tag"):
		Global.transform_content_confirmed.emit()
		project.selected_cels.clear()
		var from := 0
		var to := project.frames.size() - 1
		for tag in project.animation_tags:
			if project.current_frame + 1 >= tag.from && project.current_frame + 1 <= tag.to:
				from = tag.from - 1
				to = mini(to, tag.to - 1)
		if project.current_frame < to:
			project.change_cel(project.current_frame + 1, -1)
		else:
			project.change_cel(from, -1)
	elif event.is_action_pressed(&"go_to_previous_frame_with_same_tag"):
		Global.transform_content_confirmed.emit()
		project.selected_cels.clear()
		var from := 0
		var to := project.frames.size() - 1
		for tag in project.animation_tags:
			if project.current_frame + 1 >= tag.from && project.current_frame + 1 <= tag.to:
				from = tag.from - 1
				to = mini(to, tag.to - 1)
		if project.current_frame > from:
			project.change_cel(project.current_frame - 1, -1)
		else:
			project.change_cel(to, -1)

	var mouse_pos := get_global_mouse_position()
	var timeline_rect := Rect2(global_position, size)
	if timeline_rect.has_point(mouse_pos):
		if Input.is_key_pressed(KEY_CTRL) and not compact_timeline:
			var zoom := 2 * int(event.is_action("zoom_in")) - 2 * int(event.is_action("zoom_out"))
			cel_size += zoom
			if zoom != 0:
				get_viewport().set_input_as_handled()


## Delete is a timeline-only command. Do not steal the same key from text
## fields, other panels or the canvas selection tools.
func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var key := event as InputEventKey
	if (
		not key.pressed or key.echo or key.keycode != KEY_DELETE
		or key.ctrl_pressed or key.alt_pressed or key.shift_pressed or key.meta_pressed
	):
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or focus is SpinBox:
		return
	var hovered := get_viewport().gui_get_hovered_control()
	var focus_in_timeline := is_instance_valid(focus) and (
		cel_vbox.is_ancestor_of(focus) or layer_vbox.is_ancestor_of(focus)
		or frame_hbox.is_ancestor_of(focus)
	)
	var mouse_in_timeline := is_instance_valid(hovered) and (
		cel_vbox.is_ancestor_of(hovered) or layer_vbox.is_ancestor_of(hovered)
		or frame_hbox.is_ancestor_of(hovered)
	)
	if not focus_in_timeline and not mouse_in_timeline:
		return
	if clear_cel_contents(Global.current_project.selected_cels):
		get_viewport().set_input_as_handled()


## Clear all eligible selected cels as one undoable Draw action. Linked
## cels share one replacement so the link remains intact; deduplicate their
## members to avoid applying multiple undo steps to the same cel.
func clear_cel_contents(indices: Array) -> bool:
	var project := Global.current_project
	var replacements: Dictionary = {}
	for coords in indices:
		if not coords is Array or coords.size() != 2:
			continue
		var frame_index: int = int(coords[0])
		var layer_index: int = int(coords[1])
		if (
			frame_index < 0 or frame_index >= project.frames.size()
			or layer_index < 0 or layer_index >= project.layers.size()
			or project.layers[layer_index].is_locked_in_hierarchy()
		):
			continue
		var cel := project.frames[frame_index].cels[layer_index]
		if not cel is PixelCel:
			continue
		var members: Array = [cel] if cel.link_set == null else cel.link_set.get("cels", [])
		var empty_content: Variant = cel.create_empty_content()
		for member in members:
			if member is PixelCel and not replacements.has(member):
				replacements[member] = empty_content
	if replacements.is_empty():
		return false

	project.undo_redo.create_action("Draw")
	for affected_cel in replacements:
		var old_content: Variant = affected_cel.get_content()
		project.undo_redo.add_do_method(
			affected_cel.set_content.bind(replacements[affected_cel])
		)
		project.undo_redo.add_undo_method(affected_cel.set_content.bind(old_content))
	# Refresh every cel affected by shared linked content, including cells
	# outside the selection, without redrawing unrelated frames.
	for frame_index in project.frames.size():
		for layer_index in project.layers.size():
			if replacements.has(project.frames[frame_index].cels[layer_index]):
				project.undo_redo.add_do_method(
					Global.undo_or_redo.bind(false, frame_index, layer_index, project)
				)
				project.undo_redo.add_undo_method(
					Global.undo_or_redo.bind(true, frame_index, layer_index, project)
				)
	project.undo_redo.commit_action()
	return true


## OS file drops do not use Control._drop_data; the Main.files_dropped
## callback asks the timeline which visible cel lies under the mouse.
func get_cel_at_drop_position(mouse_position: Vector2) -> Vector2i:
	if (
		not cel_vbox.is_visible_in_tree()
		or not timeline_scroll.get_global_rect().has_point(mouse_position)
		or not frame_scroll_container.get_global_rect().has_point(mouse_position)
	):
		return Vector2i(-1, -1)
	var project := Global.current_project
	for layer_index in project.layers.size():
		var row_index := cel_vbox.get_child_count() - layer_index - 1
		if row_index < 0 or row_index >= cel_vbox.get_child_count():
			continue
		var row := cel_vbox.get_child(row_index) as Control
		if not row.visible or not row.get_global_rect().has_point(mouse_position):
			continue
		for frame_index in mini(project.frames.size(), row.get_child_count()):
			var button := row.get_child(frame_index) as Control
			if button.get_global_rect().has_point(mouse_position):
				return Vector2i(frame_index, layer_index)
	return Vector2i(-1, -1)


func reset_settings() -> void:
	%CompactTimeline.set_pressed_no_signal(false)
	_on_compact_timeline_toggled(false)
	cel_size = 36
	%OnionSkinningOpacity.value = 60.0
	%PastOnionSkinning.value = 1
	%FutureOnionSkinning.value = 1
	%BlueRedMode.button_pressed = false
	%OnionCurrentLayerOnly.set_pressed_no_signal(false)
	_on_onion_current_layer_only_toggled(false)
	%PastPlacement.select(0)
	%FuturePlacement.select(0)
	%PastPlacement.item_selected.emit(0)
	%FuturePlacement.item_selected.emit(0)
	for onion_skinning_node: Node2D in get_tree().get_nodes_in_group("canvas_onion_skinning"):
		onion_skinning_node.opacity = 0.6
		onion_skinning_node.queue_redraw()


func _get_minimum_size() -> Vector2:
	# X targets enough to see layers, 1 frame, vertical scrollbar, and padding
	# Y targets enough to see 1 layer
	if not is_instance_valid(layer_vbox) or not cel_vbox.is_visible_in_tree():
		return Vector2.ZERO
	return Vector2(layer_vbox.size.x + cel_size + 26, cel_size + 127)


func _frame_scroll_changed(_value: float) -> void:
	# Update the tag scroll as well:
	adjust_scroll_container()


func _on_LayerVBox_resized() -> void:
	frame_scroll_bar.offset_left = frame_scroll_container.position.x
	# It doesn't update properly without awaits (for the first time after Pixelorama starts)
	await get_tree().process_frame
	await get_tree().process_frame
	adjust_scroll_container()


func adjust_scroll_container() -> void:
	tag_spacer.custom_minimum_size.x = (
		frame_scroll_container.global_position.x - tag_scroll_container.global_position.x
	)
	tag_scroll_container.get_child(0).custom_minimum_size.x = frame_hbox.size.x
	tag_container.custom_minimum_size = frame_hbox.size
	tag_scroll_container.scroll_horizontal = frame_scroll_bar.value
	_refresh_playback_range_geometry()


## The ruler occupies a row below the tag row and shares the same horizontal
## offset/scroll as the frame-header grid, even with a resizable layer panel.
func _refresh_playback_range_geometry() -> void:
	if not is_instance_valid(playback_range_bar) or not is_instance_valid(frame_hbox):
		return
	playback_range_spacer.custom_minimum_size.x = maxf(
		0.0, frame_scroll_container.global_position.x - playback_range_scroll.global_position.x
	)
	playback_range_bar.custom_minimum_size.x = frame_hbox.size.x
	playback_range_scroll.scroll_horizontal = int(frame_scroll_bar.value)
	playback_range_bar.queue_redraw()


## Convert zero-based stored endpoints to one-based values for the inspector.
## Updating the numeric widgets must not write to the project again.
func _refresh_playback_range_controls() -> void:
	if not is_instance_valid(playback_range_start_spin):
		return
	var project := Global.current_project
	if not is_instance_valid(project):
		return
	var count: int = maxi(1, project.frames.size())
	var last: int = count - 1
	var start: int = clampi(project.playback_range_start, 0, last)
	var finish: int = (
		last if project.playback_range_end < 0
		else clampi(project.playback_range_end, start, last)
	)
	playback_range_start_spin.max_value = float(count)
	playback_range_end_spin.max_value = float(count)
	playback_range_enabled_box.set_pressed_no_signal(project.playback_range_enabled)
	playback_range_start_spin.editable = project.playback_range_enabled
	playback_range_end_spin.editable = project.playback_range_enabled
	playback_range_start_spin.set_value_no_signal(float(start + 1))
	playback_range_end_spin.set_value_no_signal(float(finish + 1))
	playback_range_bar.queue_redraw()


func set_manual_playback_range(start_index: int, end_index: int) -> void:
	var project := Global.current_project
	if project.frames.is_empty():
		return
	var last: int = project.frames.size() - 1
	var start: int = clampi(start_index, 0, last)
	var finish: int = clampi(end_index, start, last)
	if (
		project.playback_range_enabled
		and project.playback_range_start == start
		and project.playback_range_end == finish
	):
		return
	project.playback_range_enabled = true
	project.playback_range_start = start
	project.playback_range_end = finish
	project.has_changed = true
	calculate_start_end(project)
	_refresh_playback_range_controls()


func _on_playback_range_enabled_toggled(enabled: bool) -> void:
	var project := Global.current_project
	if project.playback_range_enabled == enabled:
		return
	project.playback_range_enabled = enabled
	project.has_changed = true
	calculate_start_end(project)
	_refresh_playback_range_controls()


func _on_playback_range_start_changed(value: float) -> void:
	var project := Global.current_project
	var new_start: int = int(value) - 1
	var end: int = (
		project.frames.size() - 1 if project.playback_range_end < 0
		else project.playback_range_end
	)
	set_manual_playback_range(new_start, maxi(new_start, end))


func _on_playback_range_end_changed(value: float) -> void:
	var project := Global.current_project
	var new_end: int = int(value) - 1
	set_manual_playback_range(mini(new_end, project.playback_range_start), new_end)


func _on_LayerFrameSplitContainer_gui_input(event: InputEvent) -> void:
	Global.config_cache.set_value("timeline", "layer_size", layer_frame_h_split.split_offset)
	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_LEFT
		and not event.pressed
	):
		update_minimum_size()  # After you're done resizing the layers, update min size


func _cel_size_changed(value: int) -> void:
	if compact_timeline and value != COMPACT_CEL_SIZE:
		return
	var next_size := clampi(value, min_cel_size, max_cel_size)
	if cel_size == next_size:
		return
	cel_size = next_size
	cel_size_slider.value = cel_size
	update_minimum_size()
	if not compact_timeline:
		normal_cel_size = cel_size
		Global.config_cache.set_value("timeline", "cel_size", cel_size)
	for layer_button: Control in layer_vbox.get_children():
		layer_button.custom_minimum_size.y = cel_size
		layer_button.size.y = cel_size
	for cel_hbox: Control in cel_vbox.get_children():
		for cel_button: Control in cel_hbox.get_children():
			cel_button.custom_minimum_size.x = cel_size
			cel_button.custom_minimum_size.y = cel_size
			cel_button.size.x = cel_size
			cel_button.size.y = cel_size

	for frame_id: Control in frame_hbox.get_children():
		frame_id.custom_minimum_size.x = cel_size
		frame_id.size.x = cel_size

	for tag_c: Control in tag_container.get_children():
		tag_c.update_position_and_size()



func _on_compact_timeline_toggled(enabled: bool) -> void:
	if compact_timeline == enabled:
		return
	_changing_compact_mode = true
	if enabled:
		normal_cel_size = cel_size
	compact_timeline = enabled
	min_cel_size = (
		COMPACT_CEL_SIZE
		if enabled
		else get_tree().current_scene.theme.default_font_size + CEL_MIN_SIZE_OFFSET
	)
	# Remember the regular cell size separately so turning compact mode off
	# restores the user's previous size instead of locking them at 20px.
	cel_size = COMPACT_CEL_SIZE if enabled else normal_cel_size
	cel_size_slider.editable = not enabled
	cel_size_slider.modulate.a = 0.5 if enabled else 1.0
	for layer_button in layer_vbox.get_children():
		if layer_button is LayerButton:
			layer_button.apply_compact_layout(enabled)
	for cel_hbox in cel_vbox.get_children():
		for cel_button in cel_hbox.get_children():
			if cel_button is Button and cel_button.has_method("apply_compact_layout"):
				cel_button.apply_compact_layout(enabled)
	for frame_button in frame_hbox.get_children():
		if frame_button.has_method("apply_compact_layout"):
			frame_button.apply_compact_layout(enabled)
	_changing_compact_mode = false
	Global.config_cache.set_value("timeline", "compact", enabled)
	# Compact resizing rebuilds the frame buttons' local styleboxes. Restore
	# the active guide / header-connected range outline after that rebuild.
	if (
		frame_hbox.get_child_count() == Global.current_project.frames.size()
		and layer_vbox.get_child_count() == Global.current_project.layers.size()
	):
		_refresh_timeline_selection_appearance()


## Fill the blend modes OptionButton with items
func _fill_blend_modes_option_button() -> void:
	blend_modes_button.clear()
	var selected_layers_are_groups := true
	if Global.current_project.layers.size() == 0:
		selected_layers_are_groups = false
	else:
		for idx_pair in Global.current_project.selected_cels:
			var layer := Global.current_project.layers[idx_pair[1]]
			if not layer is GroupLayer:
				selected_layers_are_groups = false
				break
	if selected_layers_are_groups:
		# Special blend mode that appears only when group layers are selected
		blend_modes_button.add_item("Pass through", BaseLayer.BlendModes.PASS_THROUGH)
	blend_modes_button.add_item("Normal", BaseLayer.BlendModes.NORMAL)
	blend_modes_button.add_item("Erase", BaseLayer.BlendModes.ERASE)
	blend_modes_button.add_separator("Darken")
	blend_modes_button.add_item("Darken", BaseLayer.BlendModes.DARKEN)
	blend_modes_button.add_item("Multiply", BaseLayer.BlendModes.MULTIPLY)
	blend_modes_button.add_item("Color burn", BaseLayer.BlendModes.COLOR_BURN)
	blend_modes_button.add_item("Linear burn", BaseLayer.BlendModes.LINEAR_BURN)
	blend_modes_button.add_separator("Lighten")
	blend_modes_button.add_item("Lighten", BaseLayer.BlendModes.LIGHTEN)
	blend_modes_button.add_item("Screen", BaseLayer.BlendModes.SCREEN)
	blend_modes_button.add_item("Color dodge", BaseLayer.BlendModes.COLOR_DODGE)
	blend_modes_button.add_item("Add", BaseLayer.BlendModes.ADD)
	blend_modes_button.add_separator("Contrast")
	blend_modes_button.add_item("Overlay", BaseLayer.BlendModes.OVERLAY)
	blend_modes_button.add_item("Soft light", BaseLayer.BlendModes.SOFT_LIGHT)
	blend_modes_button.add_item("Hard light", BaseLayer.BlendModes.HARD_LIGHT)
	blend_modes_button.add_separator("Inversion")
	blend_modes_button.add_item("Difference", BaseLayer.BlendModes.DIFFERENCE)
	blend_modes_button.add_item("Exclusion", BaseLayer.BlendModes.EXCLUSION)
	blend_modes_button.add_item("Subtract", BaseLayer.BlendModes.SUBTRACT)
	blend_modes_button.add_item("Divide", BaseLayer.BlendModes.DIVIDE)
	blend_modes_button.add_separator("Component")
	blend_modes_button.add_item("Hue", BaseLayer.BlendModes.HUE)
	blend_modes_button.add_item("Saturation", BaseLayer.BlendModes.SATURATION)
	blend_modes_button.add_item("Color", BaseLayer.BlendModes.COLOR)
	blend_modes_button.add_item("Luminosity", BaseLayer.BlendModes.LUMINOSITY)
	blend_modes_button.add_separator("Masking")
	blend_modes_button.add_item("Intersection", BaseLayer.BlendModes.INTERSECTION)
	blend_modes_button.add_item("Match colors", BaseLayer.BlendModes.MATCH_COLORS)


func _on_blend_modes_item_selected(index: int) -> void:
	var project := Global.current_project
	var current_mode := blend_modes_button.get_item_id(index)
	if Global.layer_blend_mode_undoable:
		project.undo_redo.create_action("Set Blend Mode")
		for idx_pair in project.selected_cels:
			var layer := project.layers[idx_pair[1]]
			var previous_mode := layer.blend_mode
			project.undo_redo.add_do_property(layer, "blend_mode", current_mode)
			project.undo_redo.add_undo_property(layer, "blend_mode", previous_mode)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_do_method(_update_layer_settings_ui)
		project.undo_redo.add_do_method(_update_layers)
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.add_undo_method(_update_layer_settings_ui)
		project.undo_redo.add_undo_method(_update_layers)
		project.undo_redo.commit_action()
	else:
		for idx_pair in project.selected_cels:
			var layer := project.layers[idx_pair[1]]
			layer.blend_mode = current_mode as BaseLayer.BlendModes
			_update_layer_settings_ui()
			_update_layers()


func _update_layers() -> void:
	Global.canvas.update_all_layers = true
	Global.canvas.draw_layers()


func add_frame() -> void:
	var project := Global.current_project
	var frame_add_index := project.current_frame + 1
	project.undo_redo.create_action("Add Frame")
	undo_redo_add_frames([frame_add_index])
	project.undo_redo.add_do_method(project.change_cel.bind(project.current_frame + 1))
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()
	# It doesn't update properly without awaits
	await get_tree().process_frame
	await get_tree().process_frame
	adjust_scroll_container()


## This method adds a new frame assuming that an undo action is already created, hence it can be
## reused in multiple undo actions like adding frame, cloning cel etc. Returns the new frame for
## further adjustment outside of this method.
func undo_redo_add_frames(frame_add_indices: PackedInt32Array) -> Dictionary[int, Frame]:
	var project := Global.current_project
	var new_frames: Dictionary[int, Frame] = {}
	var new_animation_tags := project.animation_tags.duplicate()
	frame_add_indices.sort()
	for frame_add_index in frame_add_indices:
		var frame := project.new_empty_frame()
		new_frames[frame_add_index] = frame
		for l in range(project.layers.size()):
			if project.layers[l].new_cels_linked:  # If the link button is pressed
				var prev_cel := project.frames[project.current_frame].cels[l]
				if prev_cel.link_set == null:
					prev_cel.link_set = {}
					project.undo_redo.add_do_method(
						project.layers[l].link_cel.bind(prev_cel, prev_cel.link_set)
					)
					project.undo_redo.add_undo_method(
						project.layers[l].link_cel.bind(prev_cel, null)
					)
				frame.cels[l].set_content(prev_cel.get_content(), prev_cel.image_texture)
				frame.cels[l].link_set = prev_cel.link_set

		# Code to PUSH AHEAD tags starting after the frame
		# Loop through the tags to create new classes for them, so that they won't be the same
		# as Global.current_project.animation_tags's classes. Needed for undo/redo to work properly.
		for i in new_animation_tags.size():
			new_animation_tags[i] = new_animation_tags[i].duplicate()
		# Loop through the tags to see if the frame is in one
		for tag in new_animation_tags:
			if frame_add_index >= tag.from && frame_add_index <= tag.to:
				tag.to += 1
			elif (frame_add_index) < tag.from:
				tag.from += 1
				tag.to += 1
	# NOTE: It is assumed that new_frames.values() and new_frames.keys() are in correct order.
	project.undo_redo.add_do_method(project.add_frames.bind(new_frames.values(), new_frames.keys()))
	project.undo_redo.add_undo_method(project.remove_frames.bind(new_frames.keys()))
	project.undo_redo.add_do_property(project, "animation_tags", new_animation_tags)
	project.undo_redo.add_undo_property(project, "animation_tags", project.animation_tags)
	return new_frames


func _on_DeleteFrame_pressed() -> void:
	delete_frames()


func delete_frames(indices: PackedInt32Array = []) -> void:
	var project := Global.current_project
	if project.frames.size() == 1:
		return

	if indices.size() == 0:
		for cel in Global.current_project.selected_cels:
			var f: int = cel[0]
			if not f in indices:
				indices.append(f)
		indices.sort()

	if indices.size() == project.frames.size():
		indices.remove_at(indices.size() - 1)  # Ensure the project has at least 1 frame

	var current_frame := mini(project.current_frame, project.frames.size() - indices.size() - 1)
	var frames: Array[Frame] = []
	var frame_correction := 0  # Only needed for tag adjustment

	var new_animation_tags := project.animation_tags.duplicate()
	# Loop through the tags to create new classes for them, so that they won't be the same
	# as Global.current_project.animation_tags's classes. Needed for undo/redo to work properly.
	for i in new_animation_tags.size():
		new_animation_tags[i] = new_animation_tags[i].duplicate()

	for f in indices:
		frames.append(project.frames[f])

		# Loop through the tags to see if the frame is in one
		f -= frame_correction  # Erasing made frames indexes 1 step ahead their intended tags
		var tag_correction := 0  # needed when tag is erased
		for tag_ind in new_animation_tags.size():
			var tag = new_animation_tags[tag_ind - tag_correction]
			if f + 1 >= tag.from && f + 1 <= tag.to:
				if tag.from == tag.to:  # If we're deleting the only frame in the tag
					new_animation_tags.erase(tag)
					tag_correction += 1
				else:
					tag.to -= 1
			elif f + 1 < tag.from:
				tag.from -= 1
				tag.to -= 1
		frame_correction += 1  # Compensation for the next batch

	project.undo_redo.create_action("Remove Frame")
	project.undo_redo.add_do_method(project.remove_frames.bind(indices))
	project.undo_redo.add_undo_method(project.add_frames.bind(frames, indices))
	project.undo_redo.add_do_property(project, "animation_tags", new_animation_tags)
	project.undo_redo.add_undo_property(project, "animation_tags", project.animation_tags)
	project.undo_redo.add_do_method(project.change_cel.bind(current_frame))
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()
	# It doesn't update properly without awaits
	await get_tree().process_frame
	await get_tree().process_frame
	adjust_scroll_container()


func _on_CopyFrame_pressed() -> void:
	copy_frames([], -1, range_selection_source == RangeSelectionSource.FRAMES)


## Copies frames located at [param indices] and inserts them at [param destination].
## When [param destination] is -1, the new frames will be placed right next to the last frame in
## [param destination]. if [param select_all_cels] is [code]true[/code] then all of the new copied
## cels will be selected, otherwise only the cels corresponding to the original selected cels will
## get selected. if [param tag_name_from] holds an animation tag then a tag of it's name will be
## created over the new frames.
## [br]Note: [param indices] must be in ascending order
func copy_frames(
	indices := [],
	destination := -1,
	select_all_cels := true,
	tag_name_from: AnimationTag = null,
	destination_is_insertion_index := false,
	reverse_copy := false
) -> void:
	Global.transform_content_confirmed.emit()
	var project := Global.current_project

	if indices.size() == 0:
		for cel in Global.current_project.selected_cels:
			var f: int = cel[0]
			if not f in indices:
				indices.append(f)
		indices.sort()
	if indices.is_empty():
		return

	var copied_frames: Array[Frame] = []
	var copied_indices := PackedInt32Array()  # the indices of newly copied frames

	if destination_is_insertion_index:
		var insertion := clampi(destination, 0, project.frames.size())
		copied_indices = range(insertion, insertion + indices.size())
	elif destination != -1:
		copied_indices = range(destination + 1, (destination + 1) + indices.size())
	else:
		copied_indices = range(indices[-1] + 1, indices[-1] + 1 + indices.size())
	var new_animation_tags := project.animation_tags.duplicate()
	# Loop through the tags to create new classes for them, so that they won't be the same
	# as project.animation_tags's classes. Needed for undo/redo to work properly.
	for i in new_animation_tags.size():
		new_animation_tags[i] = new_animation_tags[i].duplicate()
	project.undo_redo.create_action("Add Frame")
	var last_focus_cels := []
	var source_order = indices.duplicate()
	if reverse_copy:
		source_order.reverse()
	for f in source_order:
		var src_frame := project.frames[f]
		var new_frame := Frame.new()
		copied_frames.append(new_frame)

		new_frame.duration = src_frame.duration
		new_frame.playback_ignored = src_frame.playback_ignored
		new_frame.user_data = src_frame.user_data
		for l in range(project.layers.size()):
			if [f, l] in project.selected_cels:
				last_focus_cels.append([copied_indices[source_order.find(f)], l])
			var src_cel := project.frames[f].cels[l]  # Cel we're copying from, the source
			var new_cel := src_cel.duplicate_cel()
			if project.layers[l].new_cels_linked:
				if src_cel.link_set == null:
					src_cel.link_set = {}
					project.undo_redo.add_do_method(
						project.layers[l].link_cel.bind(src_cel, src_cel.link_set)
					)
					project.undo_redo.add_undo_method(
						project.layers[l].link_cel.bind(src_cel, null)
					)
				new_cel.set_content(src_cel.get_content(), src_cel.image_texture)
				new_cel.link_set = src_cel.link_set
			else:
				new_cel.set_content(src_cel.copy_content())

			new_frame.cels.append(new_cel)

		# After adding one frame, loop through the tags to see if the frame was in an animation tag
		for tag in new_animation_tags:
			if copied_indices[0] >= tag.from && copied_indices[0] <= tag.to:
				tag.to += 1
			elif copied_indices[0] < tag.from:
				tag.from += 1
				tag.to += 1
	if tag_name_from:
		new_animation_tags.append(
			AnimationTag.new(
				tag_name_from.name,
				tag_name_from.color,
				copied_indices[0] + 1,
				copied_indices[-1] + 1
			)
		)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	# Note: temporarily set the selected cels to an empty array (needed for undo/redo)
	project.undo_redo.add_do_property(project, "selected_cels", [])
	project.undo_redo.add_undo_property(project, "selected_cels", [])
	project.undo_redo.add_do_method(project.add_frames.bind(copied_frames, copied_indices))
	project.undo_redo.add_undo_method(project.remove_frames.bind(copied_indices))
	if select_all_cels:
		var all_new_cels := []
		# Select all the new frames so that it is easier to move/offset collectively if user wants
		# To ease animation workflow, new current frame is the first copied frame instead of the last
		var range_start := copied_indices[-1]
		var range_end := copied_indices[0]
		var frame_diff_sign := signi(range_end - range_start)
		if frame_diff_sign == 0:
			frame_diff_sign = 1
		for i in range(range_start, range_end + frame_diff_sign, frame_diff_sign):
			for j in range(0, project.layers.size()):
				var frame_layer := [i, j]
				if !all_new_cels.has(frame_layer):
					all_new_cels.append(frame_layer)
		project.undo_redo.add_do_property(project, "selected_cels", all_new_cels)
		project.undo_redo.add_do_method(project.change_cel.bind(range_end))
	else:
		project.undo_redo.add_do_property(project, "selected_cels", last_focus_cels)
		project.undo_redo.add_do_method(project.change_cel.bind(copied_indices[0]))
	project.undo_redo.add_undo_property(project, "selected_cels", project.selected_cels)
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_do_property(project, "animation_tags", new_animation_tags)
	project.undo_redo.add_undo_property(project, "animation_tags", project.animation_tags)
	project.undo_redo.commit_action()


func reverse_copy_frames(indices: PackedInt32Array) -> void:
	if indices.is_empty():
		return
	var ordered := indices.duplicate()
	ordered.sort()
	select_frame_range_source()
	copy_frames(ordered, -1, true, null, false, true)


func _on_MoveLeft_pressed() -> void:
	if Global.current_project.current_frame == 0:
		return
	move_frames(Global.current_project.current_frame, -1)


func _on_MoveRight_pressed() -> void:
	if Global.current_project.current_frame == Global.current_project.frames.size() - 1:
		return
	move_frames(Global.current_project.current_frame, 1)


func move_frames(frame: int, rate: int) -> void:
	var project := Global.current_project
	var frame_indices: PackedInt32Array = []
	var moved_frame_indices: PackedInt32Array = []
	for cel in project.selected_cels:
		var frame_index: int = cel[0]
		if not frame_indices.has(frame_index):
			frame_indices.append(frame_index)
			moved_frame_indices.append(frame_index + rate)
	frame_indices.sort()
	moved_frame_indices.sort()
	if not frame in frame_indices:
		frame_indices = [frame]
		moved_frame_indices = [frame + rate]
	for moved_index in moved_frame_indices:
		# Don't allow frames to be moved if they are out of bounds
		if moved_index < 0 or moved_index >= project.frames.size():
			return

	# Code to RECALCULATE tags due to frame movement
	var new_animation_tags := project.animation_tags.duplicate()
	# Loop through the tags to create new classes for them, so that they won't be the same
	# as Global.current_project.animation_tags's classes. Needed for undo/redo to work properly.
	for i in new_animation_tags.size():
		new_animation_tags[i] = new_animation_tags[i].duplicate()
	for tag: AnimationTag in new_animation_tags:
		if tag.from - 1 in frame_indices:  # check if the calculation is needed
			# move tag if all it's frames are moved
			if tag.frames_array().all(func(element): return element in frame_indices):
				tag.from += moved_frame_indices[0] - frame_indices[0]
				tag.to += moved_frame_indices[0] - frame_indices[0]
				continue
		var new_from := tag.from
		var new_to := tag.to
		for i in frame_indices:  # calculation of new tag positions (When frames are taken away)
			if tag.has_frame(i):
				new_to -= 1
			elif i < tag.to - 1:
				new_from -= 1
				new_to -= 1
		tag.from = new_from
		tag.to = new_to
		# calculation of new tag positions (When frames are added back)
		for i in moved_frame_indices:
			if tag.has_frame(i) or i == tag.to:
				tag.to += 1
			elif i < tag.from - 1:
				tag.from += 1
				tag.to += 1

	project.undo_redo.create_action("Change Frame Order")
	project.undo_redo.add_do_method(project.move_frames.bind(frame_indices, moved_frame_indices))
	project.undo_redo.add_undo_method(project.move_frames.bind(moved_frame_indices, frame_indices))
	project.undo_redo.add_do_property(project, "animation_tags", new_animation_tags)
	project.undo_redo.add_undo_property(project, "animation_tags", project.animation_tags)

	# If current frame was part of the moved frames (select all  frames)
	if project.current_frame in frame_indices:
		var all_new_cels := []
		# Select all the new frames so that it is easier to move/offset collectively if user wants
		# To ease animation workflow, new current frame is the first copied frame instead of the last
		var range_start := moved_frame_indices[-1]
		var range_end := moved_frame_indices[0]
		var frame_diff_sign := signi(range_end - range_start)
		if frame_diff_sign == 0:
			frame_diff_sign = 1
		for i in range(range_start, range_end + frame_diff_sign, frame_diff_sign):
			for j in range(0, project.layers.size()):
				var frame_layer := [i, j]
				if !all_new_cels.has(frame_layer):
					all_new_cels.append(frame_layer)
		project.undo_redo.add_do_property(project, "selected_cels", all_new_cels)
		project.undo_redo.add_do_method(project.change_cel.bind(frame + rate))
	else:
		project.undo_redo.add_do_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_undo_method(project.change_cel.bind(project.current_frame))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func reverse_frames(indices: PackedInt32Array = []) -> void:
	if indices.size() < 2:
		return
	indices = indices.duplicate()
	indices.sort()
	var project := Global.current_project
	project.undo_redo.create_action("Change Frame Order")
	project.undo_redo.add_do_method(project.reverse_frames.bind(indices))
	project.undo_redo.add_undo_method(project.reverse_frames.bind(indices))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.commit_action()


func _on_OnionSkinning_pressed() -> void:
	Global.onion_skinning = !Global.onion_skinning
	Global.canvas.refresh_onion()
	var texture_button: TextureRect = onion_skinning_button.get_child(0)
	if Global.onion_skinning:
		Global.change_button_texturerect(texture_button, "onion_skinning.png")
	else:
		Global.change_button_texturerect(texture_button, "onion_skinning_off.png")


func _on_timeline_settings_button_pressed() -> void:
	var popup_size := timeline_settings.size
	var pos := Vector2i(onion_skinning_button.global_position) - popup_size
	timeline_settings.popup_on_parent(Rect2i(pos.x - 16, pos.y + 32, popup_size.x, popup_size.y))


func _on_LoopAnim_pressed() -> void:
	var texture_button: TextureRect = loop_animation_button.get_child(0)
	match animation_loop:
		LoopType.NO:
			animation_loop = LoopType.CYCLE
			Global.change_button_texturerect(texture_button, "loop.png")
			loop_animation_button.tooltip_text = "Cycle loop"
		LoopType.CYCLE:
			animation_loop = LoopType.PINGPONG
			Global.change_button_texturerect(texture_button, "loop_pingpong.png")
			loop_animation_button.tooltip_text = "Ping-pong loop"
		LoopType.PINGPONG:
			animation_loop = LoopType.CYCLE
			Global.change_button_texturerect(texture_button, "loop.png")
			loop_animation_button.tooltip_text = "Cycle loop"


func _on_PlayForward_toggled(button_pressed: bool) -> void:
	if button_pressed:
		Global.change_button_texturerect(play_forward.get_child(0), "pause.png")
	else:
		Global.change_button_texturerect(play_forward.get_child(0), "play.png")
	play_animation(button_pressed, true)


func _on_PlayBackwards_toggled(button_pressed: bool) -> void:
	if button_pressed:
		Global.change_button_texturerect(play_backwards.get_child(0), "pause.png")
	else:
		Global.change_button_texturerect(play_backwards.get_child(0), "play_backwards.png")
	play_animation(button_pressed, false)


## Called on each frame of the animation
## Mark only timer-driven frame advances as safe to reuse cached rendered
## images. Manual scrubbing, edits and other frame changes invalidate the cache.
func _playback_change_cel(frame_index: int, layer_index: int) -> void:
	Global.canvas.prepare_playback_frame_change()
	Global.current_project.change_cel(frame_index, layer_index)


func _active_playback_frames(project: Project) -> Array[int]:
	var result: Array[int] = []
	for i in range(first_frame, mini(last_frame + 1, project.frames.size())):
		if not project.frames[i].playback_ignored:
			result.append(i)
	return result


func _on_AnimationTimer_timeout() -> void:
	if benchmark_recording:
		_benchmark_playback_ticks += 1
	Global.transform_content_confirmed.emit()
	var project := Global.current_project
	if project.current_frame != animation_canon_frame:
		calculate_start_end(project)
	var active := _active_playback_frames(project)
	if active.size() < 2:
		play_forward.button_pressed = false
		play_backwards.button_pressed = false
		animation_timer.stop()
		is_animation_running = false
		Global.canvas.clear_playback_frame_cache()
		animation_finished.emit()
		return
	var next := -1
	if animation_forward:
		for i in active:
			if i > project.current_frame:
				next = i
				break
	else:
		for j in range(active.size() - 1, -1, -1):
			if active[j] < project.current_frame:
				next = active[j]
				break
	if next == -1:
		match animation_loop:
			LoopType.NO:
				play_forward.button_pressed = false
				play_backwards.button_pressed = false
				animation_timer.stop()
				is_animation_running = false
				Global.canvas.clear_playback_frame_cache()
				animation_finished.emit()
				return
			LoopType.CYCLE:
				next = active.front() if animation_forward else active.back()
			LoopType.PINGPONG:
				animation_forward = not animation_forward
				next = active[1] if animation_forward else active[active.size() - 2]
		animation_looped.emit()
	project.selected_cels.clear()
	_playback_change_cel(next, -1)
	animation_canon_frame = project.current_frame
	animation_timer.wait_time = project.frames[next].get_duration_in_seconds(project.fps)
	animation_timer.start()


func calculate_start_end(project: Project) -> void:
	first_frame = 0
	last_frame = maxi(0, project.frames.size() - 1)
	# Manual playback is independent of and takes priority over animation tags.
	if project.playback_range_enabled:
		first_frame = clampi(project.playback_range_start, 0, last_frame)
		last_frame = (
			last_frame if project.playback_range_end < 0
			else clampi(project.playback_range_end, first_frame, last_frame)
		)
		return
	if Global.play_only_tags:
		for tag in project.animation_tags:
			if project.current_frame + 1 >= tag.from && project.current_frame + 1 <= tag.to:
				first_frame = tag.from - 1
				last_frame = mini(project.frames.size() - 1, tag.to - 1)


func play_animation(play: bool, forward_dir: bool) -> void:
	var project := Global.current_project
	calculate_start_end(project)

	var active := _active_playback_frames(project)
	if play and active.size() < 2:
		if forward_dir:
			play_forward.button_pressed = false
		else:
			play_backwards.button_pressed = false
		return

	if forward_dir:
		play_backwards.toggled.disconnect(_on_PlayBackwards_toggled)
		play_backwards.button_pressed = false
		Global.change_button_texturerect(play_backwards.get_child(0), "play_backwards.png")
		play_backwards.toggled.connect(_on_PlayBackwards_toggled)
	else:
		play_forward.toggled.disconnect(_on_PlayForward_toggled)
		play_forward.button_pressed = false
		Global.change_button_texturerect(play_forward.get_child(0), "play.png")
		play_forward.toggled.connect(_on_PlayForward_toggled)

	if play:
		# A new playback session must never inherit images cached from previous
		# edits, different frame ranges, or a different project.
		Global.canvas.clear_playback_frame_cache()
		# Starting outside a manual range must not play out-of-range frames.
		if not active.has(project.current_frame):
			project.selected_cels.clear()
			project.change_cel(active.front() if forward_dir else active.back(), -1)
		animation_timer.set_one_shot(true)  # wait_time can't change correctly if it's playing
		var frame := project.frames[project.current_frame]
		animation_canon_frame = project.current_frame
		animation_timer.wait_time = frame.get_duration_in_seconds(project.fps)
		animation_timer.start()
		animation_forward = forward_dir
		animation_started.emit(forward_dir)
	else:
		animation_timer.stop()
		Global.canvas.clear_playback_frame_cache()
		animation_finished.emit()

	is_animation_running = play


## Manual navigation skips ignored frames across the whole timeline, independently
## of playback ranges and tags. Direct selection remains unrestricted.
func _step_visible_frame(direction: int) -> void:
	var project := Global.current_project
	var count := project.frames.size()
	if count == 0:
		return
	for distance in range(1, count + 1):
		var index := posmod(project.current_frame + distance * direction, count)
		if not project.frames[index].playback_ignored:
			_select_navigation_frame(index)
			return


func _select_navigation_frame(index: int) -> void:
	var project := Global.current_project
	Global.transform_content_confirmed.emit()
	project.selected_cels.clear()
	project.change_cel(index, -1)


func _on_NextFrame_pressed() -> void:
	_step_visible_frame(1)


func _on_PreviousFrame_pressed() -> void:
	_step_visible_frame(-1)


func _on_LastFrame_pressed() -> void:
	var project := Global.current_project
	for index in range(project.frames.size() - 1, -1, -1):
		if not project.frames[index].playback_ignored:
			_select_navigation_frame(index)
			return


func _on_FirstFrame_pressed() -> void:
	var project := Global.current_project
	for index in project.frames.size():
		if not project.frames[index].playback_ignored:
			_select_navigation_frame(index)
			return


func _on_FPSValue_value_changed(value: float) -> void:
	Global.current_project.fps = value
	animation_timer.wait_time = 1.0 / Global.current_project.fps


func _on_PastOnionSkinning_value_changed(value: float) -> void:
	Global.onion_skinning_past_rate = int(value)
	Global.config_cache.set_value("timeline", "past_rate", Global.onion_skinning_past_rate)
	Global.canvas.queue_redraw()


func _on_FutureOnionSkinning_value_changed(value: float) -> void:
	Global.onion_skinning_future_rate = int(value)
	Global.config_cache.set_value("timeline", "future_rate", Global.onion_skinning_future_rate)
	Global.canvas.queue_redraw()


func _on_onion_current_layer_only_toggled(enabled: bool) -> void:
	Global.onion_skinning_current_layer_only = enabled
	Global.config_cache.set_value("timeline", "onion_current_layer_only", enabled)
	Global.canvas.refresh_onion()


func _on_BlueRedMode_toggled(button_pressed: bool) -> void:
	Global.onion_skinning_blue_red = button_pressed
	Global.config_cache.set_value("timeline", "blue_red", Global.onion_skinning_blue_red)
	Global.canvas.queue_redraw()


func _on_play_only_tags_toggled(toggled_on: bool) -> void:
	Global.play_only_tags = toggled_on


func _on_PastPlacement_item_selected(index: int) -> void:
	past_above_canvas = (index == 0)
	Global.config_cache.set_value("timeline", "past_above_canvas", past_above_canvas)
	Global.canvas.get_node("OnionPast").set("show_behind_parent", !past_above_canvas)


func _on_FuturePlacement_item_selected(index: int) -> void:
	future_above_canvas = (index == 0)
	Global.config_cache.set_value("timeline", "future_above_canvas", future_above_canvas)
	Global.canvas.get_node("OnionFuture").set("show_behind_parent", !future_above_canvas)


# Layer buttons
func _on_add_layer_pressed() -> void:
	var project := Global.current_project
	var layer := PixelLayer.new(project)
	add_layer(layer, project)


func on_add_layer_list_id_pressed(id: int) -> void:
	if id == Global.LayerTypes.TILEMAP:
		new_tile_map_layer_dialog.popup_centered_clamped()
	else:
		var project := Global.current_project
		var layer: BaseLayer
		match id:
			Global.LayerTypes.PIXEL:
				layer = PixelLayer.new(project)
			Global.LayerTypes.GROUP:
				layer = GroupLayer.new(project)
			Global.LayerTypes.THREE_D:
				layer = Layer3D.new(project)
				SteamManager.set_achievement("ACH_3D_LAYER")
			Global.LayerTypes.AUDIO:
				layer = AudioLayer.new(project)
		add_layer(layer, project)


func add_layer(layer: BaseLayer, project: Project) -> void:
	var current_layer := project.layers[project.current_layer]
	var cels := []
	for f in project.frames:
		cels.append(layer.new_empty_cel())

	var new_layer_idx := project.current_layer + 1
	if current_layer is GroupLayer:
		if current_layer.expanded:
			new_layer_idx = project.current_layer
			# Make layer child of group.
			layer.parent = project.layers[project.current_layer]
		else:
			if project.layers.size() > new_layer_idx:
				var above_layer := project.layers[new_layer_idx]
				if above_layer is GroupLayer:
					layer.parent = above_layer
				else:
					layer.parent = above_layer.parent
	else:
		# Set the parent of layer to be the same as the layer below it.
		layer.parent = project.layers[project.current_layer].parent

	project.undo_redo.create_action("Add Layer")
	project.undo_redo.add_do_method(project.add_layers.bind([layer], [new_layer_idx], [cels]))
	project.undo_redo.add_undo_method(project.remove_layers.bind([new_layer_idx]))
	project.undo_redo.add_do_method(project.change_cel.bind(-1, new_layer_idx))
	project.undo_redo.add_undo_method(project.change_cel.bind(-1, project.current_layer))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()


## Layer indices increase upwards in the timeline. Inserting at the lowest
## selected index puts the entire copied block directly below the source block.
## Snapshot complete pixel/group layers without retaining the source project.
func try_copy_layers() -> bool:
	if range_selection_source != RangeSelectionSource.LAYERS or not is_visible_in_tree():
		_layer_clipboard_active = false
		return false
	var project := Global.current_project
	if not is_instance_valid(project):
		return false
	var selected := PackedInt32Array()
	for coord in project.selected_cels:
		var l: int = coord[1]
		if l >= 0 and l < project.layers.size() and not selected.has(l) and is_layer_header_range(l):
			selected.append(l)
	if selected.is_empty():
		return false
	var indices := selected.duplicate()
	for l in selected:
		for child in project.layers[l].get_children(true):
			if not indices.has(child.index):
				indices.append(child.index)
	indices.sort()
	for l in indices:
		var layer := project.layers[l]
		if not (layer is GroupLayer or (layer is PixelLayer and not layer is LayerTileMap)):
			Global.popup_error("通常のピクセルレイヤーとグループのみコピーできます。")
			return true
	Global.transform_content_confirmed.emit()
	var snapshot: Array[Dictionary] = []
	for l in indices:
		var layer := project.layers[l]
		var data := layer.serialize().duplicate(true)
		var parent_index := -1
		if is_instance_valid(layer.parent):
			parent_index = indices.find(layer.parent.index)
		data["parent"] = -1
		var links: Array = data.get("link_sets", [])
		data.erase("link_sets")
		var base := layer.get_previous_clipping_sibling()
		if not is_instance_valid(base) or not indices.has(base.index):
			data["clipping_mask"] = false
			data["clipping_inherited"] = false
		var cells: Array[Dictionary] = []
		for frame in project.frames:
			var cel := frame.cels[l]
			cells.append({"properties": cel.serialize().duplicate(true), "content": cel.copy_content()})
		snapshot.append({"group": layer is GroupLayer, "data": data, "parent": parent_index,
			"links": links, "cells": cells, "ignore_onion": layer.ignore_onion})
	_layer_clipboard = snapshot
	_layer_clipboard_frames = project.frames.size()
	_layer_clipboard_project_id = project.get_instance_id()
	_layer_clipboard_format = project.get_image_format()
	_layer_clipboard_indexed = project.is_indexed()
	_layer_clipboard_active = true
	return true


func try_paste_layers() -> bool:
	if _layer_clipboard.is_empty() or not is_visible_in_tree():
		return false
	if range_selection_source != RangeSelectionSource.LAYERS and not _layer_clipboard_active:
		return false
	var project := Global.current_project
	if not is_instance_valid(project) or project.layers.is_empty():
		return false
	if project.is_indexed() != _layer_clipboard_indexed or project.get_image_format() != _layer_clipboard_format:
		Global.popup_error("コピー元と貼り付け先のカラーモードを揃えてください。")
		return true
	if project.is_indexed() and project.get_instance_id() != _layer_clipboard_project_id:
		Global.popup_error("インデックスカラーの別プロジェクトへの貼り付けは未対応です。")
		return true
	if _layer_clipboard_frames > project.frames.size():
		var dialog := ConfirmationDialog.new()
		dialog.title = "フレーム数が異なります"
		dialog.dialog_text = "コピー元：%dコマ / 貼り付け先：%dコマ\n既存のフレーム数に合わせるか、不足分を追加してください。" % [_layer_clipboard_frames, project.frames.size()]
		dialog.get_ok_button().text = "既存フレーム数に合わせる"
		dialog.add_button("フレームを追加して全て貼り付け", true, "extend")
		dialog.confirmed.connect(func():
			if Global.current_project == project:
				_paste_layer_snapshot(false)
			dialog.queue_free()
		)
		dialog.custom_action.connect(func(action: StringName):
			if action == &"extend" and Global.current_project == project:
				_paste_layer_snapshot(true)
			dialog.queue_free()
		)
		dialog.canceled.connect(dialog.queue_free)
		Global.control.add_child(dialog)
		dialog.popup_centered()
	else:
		_paste_layer_snapshot(false)
	return true


func _paste_layer_snapshot(extend_frames: bool) -> void:
	var project := Global.current_project
	Global.transform_content_confirmed.emit()
	var anchor := project.layers[project.current_layer]
	var insertion := anchor.index + 1
	for coord in project.selected_cels:
		var l: int = coord[1]
		if l >= 0 and l < project.layers.size() and is_layer_header_range(l):
			var candidate := project.layers[l]
			if candidate.parent == anchor.parent:
				insertion = maxi(insertion, l + 1)
	var old_frame := project.current_frame
	var old_layer := project.current_layer
	var old_selection := project.selected_cels.duplicate(true)
	var old_range_end := project.playback_range_end
	var frame_count := maxi(project.frames.size(), _layer_clipboard_frames) if extend_frames else project.frames.size()
	var clones: Array[BaseLayer] = []
	var cels := []
	for entry in _layer_clipboard:
		var clone: BaseLayer
		if entry["group"]:
			clone = GroupLayer.new(project)
		else:
			clone = PixelLayer.new(project)
		clone.deserialize(entry["data"].duplicate(true))
		clone.ignore_onion = entry["ignore_onion"]
		clones.append(clone)
		var layer_cells: Array[BaseCel] = []
		for f in frame_count:
			var new_cel := clone.new_empty_cel()
			if f < _layer_clipboard_frames:
				var cell: Dictionary = entry["cells"][f]
				new_cel.deserialize(cell["properties"].duplicate(true))
				if new_cel is PixelCel:
					var content: Array = cell["content"]
					var image := ImageExtended.new()
					image.copy_from_custom(content[0], project.is_indexed())
					new_cel.set_content([image, content[1]])
			layer_cells.append(new_cel)
		for link in entry["links"]:
			var members: Array[BaseCel] = []
			for f in link["cels"]:
				if f >= 0 and f < frame_count:
					members.append(layer_cells[f])
			if members.size() < 2:
				continue
			var link_set := {"cels": members, "hue": link["hue"]}
			clone.cel_link_sets.append(link_set)
			for member in members:
				member.link_set = link_set
				member.set_content(members[0].get_content(), members[0].image_texture)
		cels.append(layer_cells)
	for i in clones.size():
		var parent_index: int = _layer_clipboard[i]["parent"]
		clones[i].parent = clones[parent_index] if parent_index >= 0 else anchor.parent
	var indices: PackedInt32Array = range(insertion, insertion + clones.size())
	var extra_indices: PackedInt32Array = range(project.frames.size(), frame_count)
	var extra_frames: Array[Frame] = []
	for f in extra_indices:
		var frame := Frame.new()
		for layer in project.layers:
			frame.cels.append(layer.new_empty_cel())
		extra_frames.append(frame)
	var copied_selection := []
	for l in indices:
		for f in frame_count:
			copied_selection.append([f, l])
	var undo := project.undo_redo
	undo.create_action("Paste Layers")
	if not extra_indices.is_empty():
		undo.add_do_method(project.add_frames.bind(extra_frames, extra_indices))
	undo.add_do_method(project.add_layers.bind(clones, indices, cels))
	undo.add_do_property(project, "selected_cels", copied_selection)
	undo.add_do_method(select_layer_range_source)
	undo.add_do_method(project.change_cel.bind(old_frame, indices[-1]))
	undo.add_do_method(Global.undo_or_redo.bind(false))
	undo.add_undo_method(project.remove_layers.bind(indices))
	if not extra_indices.is_empty():
		undo.add_undo_method(project.remove_frames.bind(extra_indices))
		undo.add_undo_property(project, "playback_range_end", old_range_end)
	undo.add_undo_property(project, "selected_cels", old_selection)
	undo.add_undo_method(project.change_cel.bind(old_frame, old_layer))
	undo.add_undo_method(Global.undo_or_redo.bind(true))
	undo.commit_action()


func duplicate_selected_layers_below() -> void:
	var project := Global.current_project
	var selected := PackedInt32Array()
	for coord in project.selected_cels:
		var index: int = coord[1]
		if index >= 0 and index < project.layers.size() and not selected.has(index):
			if is_layer_header_range(index):
				selected.append(index)
	if selected.is_empty():
		return
	var roots: Array[BaseLayer] = []
	for index in selected:
		var source := project.layers[index]
		var ancestor := source.parent
		var covered := false
		while is_instance_valid(ancestor):
			if selected.has(ancestor.index):
				covered = true
				break
			ancestor = ancestor.parent
		if not covered:
			roots.append(source)
	if roots.is_empty():
		return
	var destination_parent: BaseLayer = roots[0].parent
	var source_indices := PackedInt32Array()
	for root in roots:
		if root.parent != destination_parent:
			Global.popup_error("異なるグループに属するレイヤーは同時に複製できません。")
			return
		for child in root.get_children(true):
			if not source_indices.has(child.index):
				source_indices.append(child.index)
		if not source_indices.has(root.index):
			source_indices.append(root.index)
	source_indices.sort()
	copy_layers_at(source_indices, source_indices[0], destination_parent, true)


func _on_CloneLayer_pressed() -> void:
	var project := Global.current_project
	var source_layer := project.layers[project.current_layer]
	var selected_layers := PackedInt32Array()
	for child in source_layer.get_children(true):
		selected_layers.append(child.index)
	selected_layers.append(source_layer.index)
	copy_layers_at(selected_layers, project.current_layer + 1, source_layer.parent, false)


## Duplicate complete layers, including group descendants and every frame's
## cels, into the chosen position without mutating the source layers.
## Source indices are sorted in timeline order, children before group parent.
func copy_layers_at(
	source_indices: PackedInt32Array,
	insertion_index: int,
	destination_parent: BaseLayer,
	select_copied_layers := true
) -> void:
	if source_indices.is_empty():
		return
	Global.transform_content_confirmed.emit()
	var project := Global.current_project
	var source_layers: Array[BaseLayer] = []
	for source_index in source_indices:
		if source_index < 0 or source_index >= project.layers.size():
			return
		source_layers.append(project.layers[source_index])

	var clones: Array[BaseLayer] = []
	var cels := []  # 2D Array of Cels
	for src_layer in source_layers:
		var cl_layer: BaseLayer
		if src_layer is LayerTileMap:
			cl_layer = LayerTileMap.new(project, src_layer.tileset)
			cl_layer.place_only_mode = src_layer.place_only_mode
			cl_layer.tile_size = src_layer.tile_size
			cl_layer.tile_shape = src_layer.tile_shape
			cl_layer.tile_layout = src_layer.tile_layout
			cl_layer.tile_offset_axis = src_layer.tile_offset_axis
		else:
			cl_layer = src_layer.get_script().new(project)
			if src_layer is AudioLayer:
				cl_layer.audio = src_layer.audio
		cl_layer.project = project
		cl_layer.index = src_layer.index
		var src_layer_data: Dictionary = src_layer.serialize()
		for link_set in src_layer_data.get("link_sets", []):
			link_set["cels"].clear()  # Clear away the indices
		cl_layer.deserialize(src_layer_data)
		clones.append(cl_layer)

		cels.append([])

		for frame in project.frames:
			var src_cel := frame.cels[src_layer.index]
			var new_cel := src_cel.duplicate_cel()

			if src_cel.link_set == null:
				new_cel.set_content(src_cel.copy_content())
			else:
				new_cel.link_set = cl_layer.cel_link_sets[src_layer.cel_link_sets.find(
					src_cel.link_set
				)]
				if new_cel.link_set["cels"].size() > 0:
					var linked_cel: BaseCel = new_cel.link_set["cels"][0]
					new_cel.set_content(linked_cel.get_content(), linked_cel.image_texture)
				else:
					new_cel.set_content(src_cel.copy_content())
				new_cel.link_set["cels"].append(new_cel)

			cels[-1].append(new_cel)

	for cl_layer in clones:
		var p := source_layers.find(cl_layer.parent)
		if p > -1:  # Swap parent with clone if the parent is one of the source layers
			cl_layer.parent = clones[p]
		else:  # Root copy is placed at the drop's destination parent.
			cl_layer.parent = destination_parent

	var insertion := clampi(insertion_index, 0, project.layers.size())
	var indices: PackedInt32Array = range(insertion, insertion + clones.size())
	var previous_frame := project.current_frame
	var previous_layer := project.current_layer
	var previous_selection := project.selected_cels.duplicate(true)

	project.undo_redo.create_action("Add Layer")
	project.undo_redo.add_do_method(project.add_layers.bind(clones, indices, cels))
	project.undo_redo.add_undo_method(project.remove_layers.bind(indices))
	var copied_selection := []
	if select_copied_layers:
		for index in indices:
			for frame_index in project.frames.size():
				copied_selection.append([frame_index, index])
	else:
		copied_selection.append([previous_frame, indices[-1]])
	project.undo_redo.add_do_property(project, "selected_cels", copied_selection)
	project.undo_redo.add_undo_property(project, "selected_cels", previous_selection)
	project.undo_redo.add_do_method(project.change_cel.bind(previous_frame, indices[-1]))
	project.undo_redo.add_undo_method(project.change_cel.bind(previous_frame, previous_layer))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()


func _on_RemoveLayer_pressed() -> void:
	var project := Global.current_project
	if project.layers.size() == 1:
		return

	var indices := PackedInt32Array()
	for cel in project.selected_cels:
		var layer_index: int = cel[1]
		var layer := project.layers[layer_index]
		if not layer_index in indices:
			var children := project.layers[layer_index].get_children(true)
			for child in children:
				if not child.index in indices:
					indices.append(child.index)
			indices.append(layer.index)
	indices.sort()
	if indices.size() == project.layers.size():
		indices.remove_at(0)  # Ensure the project has at least 1 layer.

	var layers: Array[BaseLayer]
	var cels := []
	for index in indices:
		layers.append(project.layers[index])
		cels.append([])
		for frame in project.frames:
			cels[-1].append(frame.cels[index])

	project.undo_redo.create_action("Remove Layer")
	project.undo_redo.add_do_method(project.remove_layers.bind(indices))
	project.undo_redo.add_undo_method(project.add_layers.bind(layers, indices, cels))
	project.undo_redo.add_do_method(project.change_cel.bind(-1, maxi(indices[0] - 1, 0)))
	project.undo_redo.add_undo_method(project.change_cel.bind(-1, project.current_layer))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()


## Move the layer up or down in layer order and/or reparent to be deeper/shallower in the
## layer hierarchy depending on its current index and parent
func change_layer_order(up: bool) -> void:
	var project := Global.current_project
	var layer := project.layers[project.current_layer]
	var child_count := layer.get_child_count(true)
	var from_indices: PackedInt32Array = range(layer.index - child_count, layer.index + 1)
	var from_parents := []
	for l in from_indices:
		from_parents.append(project.layers[l].parent)
	var to_parents := from_parents.duplicate()
	var to_index := layer.index - child_count  # the index where the LOWEST shifted layer should end up

	if up:
		var above_layer := project.layers[project.current_layer + 1]
		if layer.parent == above_layer:  # Above is the parent, leave the parent and go up
			to_parents[-1] = above_layer.parent
			to_index = to_index + 1
		elif layer.parent != above_layer.parent:  # Above layer must be deeper in the hierarchy
			# Move layer 1 level deeper in hierarchy. Done by setting its parent to the parent of
			# above_layer, and if that is multiple levels, drop levels until its just 1
			to_parents[-1] = above_layer.parent
			while to_parents[-1].parent != layer.parent:
				to_parents[-1] = to_parents[-1].parent
		elif above_layer.accepts_child(layer):
			to_parents[-1] = above_layer
		else:
			to_index = to_index + 1
	else:  # Down
		if layer.index == child_count:  # If at the very bottom of the layer stack
			if not is_instance_valid(layer.parent):
				return
			to_parents[-1] = layer.parent.parent  # Drop a level in the hierarchy
		else:
			var below_layer := project.layers[project.current_layer - 1 - child_count]
			if layer.parent != below_layer.parent:  # If there is a hierarchy change
				to_parents[-1] = layer.parent.parent  # Drop a level in the hierarchy
			elif below_layer.accepts_child(layer):
				to_parents[-1] = below_layer
				to_index = to_index - 1
			else:
				to_index = to_index - 1

	var to_indices: PackedInt32Array = range(to_index, to_index + child_count + 1)

	project.undo_redo.create_action("Change Layer Order")
	project.undo_redo.add_do_method(project.move_layers.bind(from_indices, to_indices, to_parents))
	project.undo_redo.add_undo_method(
		project.move_layers.bind(to_indices, from_indices, from_parents)
	)
	project.undo_redo.add_do_method(project.change_cel.bind(-1, to_index + child_count))
	project.undo_redo.add_undo_method(project.change_cel.bind(-1, project.current_layer))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()


func _on_MergeDownLayer_pressed() -> void:
	var project := Global.current_project
	var indices := [project.current_layer - 1, project.current_layer]
	var bottom_layer := project.layers[project.current_layer - 1]
	flatten_layers(indices, false, bottom_layer.name)


func flatten_layers(
	indices: PackedInt32Array, only_visible := false, flattened_name := "Flattened"
) -> void:
	var project := Global.current_project
	if indices.size() <= 1:
		# If only the selected layer is about to be flattened,
		# flatten all of the layers in the project
		# If the selected layer is a group, flatten only its children.
		var layer := project.layers[indices[0]]
		if layer is GroupLayer and not only_visible:
			var child_count := layer.get_child_count(true)
			var children := layer.get_children(true)
			indices.resize(child_count + 1)
			for i in child_count:
				var child_layer := children[i]
				indices[i] = child_layer.index
			indices[-1] = layer.index
		else:
			indices.resize(project.layers.size())
			for l in project.layers:
				indices[l.index] = l.index
	else:
		for i in indices.size():
			var layer := project.layers[indices[i]]
			if layer is GroupLayer:
				for child in layer.get_children(true):
					if not indices.has(child.index):
						indices.append(child.index)
		indices.sort()
	if only_visible:
		for i in range(indices.size() - 1, -1, -1):
			var layer := project.layers[indices[i]]
			var layer_parent := layer.parent
			var should_remove := true
			while layer_parent != null:
				if indices.has(layer_parent.index):
					should_remove = false
					break
				layer_parent = layer_parent.parent
			if not layer.is_visible_in_hierarchy() and should_remove:
				indices.remove_at(i)
	if indices.size() == 0:
		return
	var bottom_layer := project.layers[indices[0]]
	var new_layer: PixelLayer
	if bottom_layer is LayerTileMap:
		new_layer = LayerTileMap.new(project, bottom_layer.tileset)
	else:
		new_layer = PixelLayer.new(project)
	new_layer.name = flattened_name
	new_layer.index = indices[0]
	var prev_layers := []
	var prev_cels := []
	var new_cels := []
	prev_cels.resize(indices.size())
	for i in indices.size():
		prev_cels[i] = []
	project.undo_redo.create_action("Flatten layers")
	for frame_index in project.frames.size():
		var frame := project.frames[frame_index]
		var textures: Array[Image] = []
		var metadata_image := Image.create(indices.size(), 4, false, Image.FORMAT_RG8)
		for i in indices.size():
			var layer_index := indices[i]
			var current_layer := project.layers[layer_index]
			prev_layers.append(current_layer)  # Store for undo purposes
			var current_cel := frame.cels[layer_index]
			prev_cels[i].append(current_cel)  # Store for undo purposes
			var current_image := current_layer.display_effects(current_cel)
			textures.append(current_image)
			DrawingAlgos.set_layer_metadata_image(current_layer, current_cel, metadata_image, i)
			if not only_visible:
				# Ensure that non-visible layers are still flattened.
				var opacity := current_cel.get_final_opacity(current_layer)
				metadata_image.set_pixel(i, 1, Color(opacity, 0.0, 0.0, 0.0))
		var texture_array := Texture2DArray.new()
		texture_array.create_from_images(textures)
		var params := {
			"layers": texture_array, "metadata": ImageTexture.create_from_image(metadata_image)
		}
		var new_image := ImageExtended.create_custom(
			project.size.x, project.size.y, false, project.get_image_format(), project.is_indexed()
		)
		# Flatten the image.
		var gen := ShaderImageEffect.new()
		gen.generate_image(new_image, DrawingAlgos.blend_layers_shader, params, project.size)
		new_image.convert_rgb_to_indexed()
		var new_cel := new_layer.new_cel_from_image(new_image)
		new_cel.shrink_to_content()
		if new_cel is CelTileMap:
			var tileset := (new_cel as CelTileMap).tileset
			var undo := tileset.serialize_undo_data()
			new_cel.update_tilemap()
			var redo := tileset.serialize_undo_data()
			project.undo_redo.add_do_method(tileset.deserialize_undo_data.bind(redo, new_cel))
			project.undo_redo.add_undo_method(tileset.deserialize_undo_data.bind(undo, new_cel))
		new_cels.append(new_cel)

	while bottom_layer.parent != null:
		if not indices.has(bottom_layer.parent.index):
			new_layer.parent = bottom_layer.parent
			break
		bottom_layer = bottom_layer.parent
	project.undo_redo.add_do_method(project.remove_layers.bind(indices))
	project.undo_redo.add_do_method(
		project.add_layers.bind([new_layer], [new_layer.index], [new_cels])
	)
	project.undo_redo.add_undo_method(project.remove_layers.bind([new_layer.index]))
	project.undo_redo.add_undo_method(project.add_layers.bind(prev_layers, indices, prev_cels))
	project.undo_redo.add_do_method(project.change_cel.bind(-1, maxi(new_layer.index, 0)))
	project.undo_redo.add_undo_method(project.change_cel.bind(-1, project.current_layer))
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
	project.undo_redo.commit_action()


func update_layer_expanded_status() -> void:
	var project := Global.current_project
	for layer_button: LayerButton in layer_vbox.get_children():
		layer_button.update_buttons()
		var expanded := project.layers[layer_button.layer_index].is_expanded_in_hierarchy()
		layer_button.visible = expanded
		cel_vbox.get_child(layer_button.get_index()).visible = expanded


## Reveal a layer picked from the canvas without expanding unrelated groups.
func reveal_canvas_picked_layer(layer_index: int) -> void:
	var project := Global.current_project
	if layer_index < 0 or layer_index >= project.layers.size():
		return
	var picked_layer := project.layers[layer_index]
	var expanded_parent := false
	for ancestor in picked_layer.get_ancestors():
		if ancestor is GroupLayer and not ancestor.expanded:
			ancestor.expanded = true
			expanded_parent = true
	if not expanded_parent:
		return
	project.has_changed = true
	update_layer_expanded_status()

	# Wait for the newly visible layer rows to finish their layout before scrolling.
	await get_tree().process_frame
	if project != Global.current_project or project.current_layer != layer_index:
		return
	if layer_index >= project.layers.size() or project.layers[layer_index] != picked_layer:
		return
	var button_index := project.layers.size() - layer_index - 1
	if button_index < 0 or button_index >= layer_vbox.get_child_count():
		return
	var layer_button := layer_vbox.get_child(button_index)
	if layer_button.visible:
		timeline_scroll.ensure_control_visible(layer_button)


func _on_opacity_slider_value_changed(value: float) -> void:
	var new_opacity := value / 100.0
	var project := Global.current_project
	if Global.layer_opacity_undoable:
		project.undo_redo.create_action("Change Layer Opacity", UndoRedo.MergeMode.MERGE_ENDS)
		for idx_pair in Global.current_project.selected_cels:
			var layer := Global.current_project.layers[idx_pair[1]]

			project.undo_redo.add_do_property(layer, "opacity", new_opacity)
			project.undo_redo.add_undo_property(layer, "opacity", layer.opacity)
			project.undo_redo.add_do_method(Global.canvas.queue_redraw)
			project.undo_redo.add_undo_method(Global.canvas.queue_redraw)
			project.undo_redo.add_do_method(_update_layer_settings_ui)
			project.undo_redo.add_undo_method(_update_layer_settings_ui)
			project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
			project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))

		project.undo_redo.commit_action()
	else:
		for idx_pair in project.selected_cels:
			var layer := project.layers[idx_pair[1]]
			layer.opacity = new_opacity
			Global.canvas.queue_redraw()
			_update_layer_settings_ui()


func _on_opacity_keyframe_button_pressed() -> void:
	var project := Global.current_project
	for idx_pair in project.selected_cels:
		var frame_idx: int = idx_pair[0]
		var layer := project.layers[idx_pair[1]]
		layer.add_keyframe_undo_redo("opacity", frame_idx, project, layer.opacity)
	opacity_keyframe_button.texture_normal = KeyframeButton.KEYFRAME_ICON
	opacity_keyframe_button.self_modulate = Color.WHITE


func _on_timeline_settings_close_requested() -> void:
	timeline_settings.hide()


func _on_timeline_settings_visibility_changed() -> void:
	Global.can_draw = not timeline_settings.visible


func _on_project_about_to_switch() -> void:
	var project := Global.current_project
	if project.layers_updated.is_connected(_update_layer_ui):
		project.layers_updated.disconnect(_update_layer_ui)
	if project.frames_updated.is_connected(_update_frame_ui):
		project.frames_updated.disconnect(_update_frame_ui)
	if project.tags_changed.is_connected(_on_animation_tags_changed):
		project.tags_changed.disconnect(_on_animation_tags_changed)


func _on_project_switched() -> void:
	var project := Global.current_project
	project_changed()
	if not project.layers_updated.is_connected(_update_layer_ui):
		project.layers_updated.connect(_update_layer_ui)
	if not project.frames_updated.is_connected(_update_frame_ui):
		project.frames_updated.connect(_update_frame_ui)
	if not project.tags_changed.is_connected(_on_animation_tags_changed):
		project.tags_changed.connect(_on_animation_tags_changed)


# Methods to update the UI in response to changes in the current project


## Keep the enum internal: callers should not access a script enum through
## a scene instance, which Godot's type checker does not always allow.
func select_cel_range_source() -> void:
	_layer_clipboard_active = false
	range_selection_source = RangeSelectionSource.CELLS


func select_layer_range_source() -> void:
	range_selection_source = RangeSelectionSource.LAYERS


func select_frame_range_source() -> void:
	_layer_clipboard_active = false
	range_selection_source = RangeSelectionSource.FRAMES


## Only header-originated full rows/columns connect the range border to the
## label/number header. Rectangles made by dragging cels do not.
func is_layer_header_range(layer_index: int) -> bool:
	if range_selection_source != RangeSelectionSource.LAYERS:
		return false
	var project := Global.current_project
	for frame_index in project.frames.size():
		if not project.selected_cels.has([frame_index, layer_index]):
			return false
	return true


func is_frame_header_range(frame_index: int) -> bool:
	if range_selection_source != RangeSelectionSource.FRAMES:
		return false
	var project := Global.current_project
	for layer_index in project.layers.size():
		if not project.selected_cels.has([frame_index, layer_index]):
			return false
	return true


## Aseprite timeline.cpp updates its selected range in
## STATE_SELECTING_CELS -> handleRangeMouseMove() on each mouse move.
## Keep the changing rectangle as a *visual* preview while Godot's drag
## runs, so only the final drop writes Project.selected_cels.
func update_drag_cel_range_preview(
	origin: Array, end_frame: int, end_layer: int, additive := false, base_cels: Array = []
) -> void:
	if origin.size() != 2:
		return
	var start := Vector2i(int(origin[0]), int(origin[1]))
	var target := Vector2i(end_frame, end_layer)
	if (
		drag_range_preview_active
		and drag_range_preview_source == RangeSelectionSource.CELLS
		and drag_range_preview_additive == additive
		and start == drag_range_preview_origin
		and target == drag_range_preview_target
	):
		return
	var next_cels: Array = []
	var seen: Dictionary[Vector2i, bool] = {}
	if additive:
		for selected_cel in base_cels:
			var key := Vector2i(int(selected_cel[0]), int(selected_cel[1]))
			if not seen.has(key):
				seen[key] = true
				next_cels.append([key.x, key.y])
	for layer_index in range(mini(start.y, target.y), maxi(start.y, target.y) + 1):
		var row_index: int = cel_vbox.get_child_count() - 1 - layer_index
		if row_index < 0 or row_index >= cel_vbox.get_child_count():
			continue
		var row := cel_vbox.get_child(row_index) as Control
		if not row.visible:
			continue
		for frame_index in range(mini(start.x, target.x), maxi(start.x, target.x) + 1):
			if frame_index >= 0 and frame_index < row.get_child_count():
				var key := Vector2i(frame_index, layer_index)
				if not seen.has(key):
					seen[key] = true
					next_cels.append([frame_index, layer_index])
	if next_cels.is_empty():
		return
	drag_range_preview_origin = start
	drag_range_preview_target = target
	drag_range_preview_source = RangeSelectionSource.CELLS
	drag_range_preview_additive = additive
	drag_range_preview_cels = next_cels
	drag_range_preview_lookup.clear()
	for cel_index in next_cels:
		drag_range_preview_lookup[Vector2i(int(cel_index[0]), int(cel_index[1]))] = true
	drag_range_preview_active = true
	_refresh_timeline_selection_appearance()


## Aseprite timeline.cpp distinguishes STATE_SELECTING_LAYERS/FRAMES from
## STATE_MOVING_RANGE. A drag in a header body previews complete rows/columns.
## Only a drag that starts from the selected outline moves or copies content.
func update_drag_header_range_preview(
	is_layer: bool, first_index: int, last_index: int
) -> void:
	var project := Global.current_project
	var source := RangeSelectionSource.LAYERS if is_layer else RangeSelectionSource.FRAMES
	var start := Vector2i(first_index, 0) if is_layer else Vector2i(0, first_index)
	var target := Vector2i(last_index, 0) if is_layer else Vector2i(0, last_index)
	if (
		drag_range_preview_active
		and drag_range_preview_source == source
		and drag_range_preview_origin == start
		and drag_range_preview_target == target
	):
		return
	var next_cels: Array = []
	for index in range(mini(first_index, last_index), maxi(first_index, last_index) + 1):
		if is_layer:
			if index < 0 or index >= project.layers.size():
				continue
			var row_index := layer_vbox.get_child_count() - 1 - index
			if row_index < 0 or row_index >= layer_vbox.get_child_count():
				continue
			if not layer_vbox.get_child(row_index).visible:
				continue
			for f in project.frames.size():
				next_cels.append([f, index])
		else:
			if index < 0 or index >= project.frames.size():
				continue
			for l in project.layers.size():
				next_cels.append([index, l])
	if next_cels.is_empty():
		return
	drag_range_preview_source = source
	drag_range_preview_origin = start
	drag_range_preview_target = target
	drag_range_preview_cels = next_cels
	drag_range_preview_lookup.clear()
	for cel_index in next_cels:
		drag_range_preview_lookup[Vector2i(cel_index[0], cel_index[1])] = true
	drag_range_preview_active = true
	_refresh_timeline_selection_appearance()


## Commit only when the header range is released, not on every drag motion.
func commit_drag_header_range(is_layer: bool, first_index: int, last_index: int) -> void:
	update_drag_header_range_preview(is_layer, first_index, last_index)
	if not drag_range_preview_active:
		return
	var project := Global.current_project
	var selected := drag_range_preview_cels.duplicate(true)
	var target := clampi(
		last_index, 0, project.layers.size() - 1 if is_layer else project.frames.size() - 1
	)
	clear_drag_cel_range_preview()
	if is_layer:
		select_layer_range_source()
	else:
		select_frame_range_source()
	project.selected_cels = selected
	if is_layer:
		project.change_cel(-1, target)
	else:
		project.change_cel(target, -1)


func clear_drag_cel_range_preview() -> void:
	if not drag_range_preview_active:
		return
	drag_range_preview_active = false
	drag_range_preview_cels.clear()
	drag_range_preview_lookup.clear()
	drag_range_preview_origin = Vector2i(-1, -1)
	drag_range_preview_target = Vector2i(-1, -1)
	drag_range_preview_source = RangeSelectionSource.CELLS
	drag_range_preview_additive = false
	_refresh_timeline_selection_appearance()


func get_displayed_selected_cels() -> Array:
	if drag_range_preview_active:
		return drag_range_preview_cels
	return Global.current_project.selected_cels


## Fast path for animation playback. All frame/layer headers and every cel
## were being restyled on each timer tick (frames * layers). Normal editing,
## drag previews, and other multi-cel selections keep the full refresh.
func _refresh_timeline_playback_appearance() -> void:
	var project := Global.current_project
	if (
		not _timeline_selection_cache_valid
		or project != _rendered_project
		or _rendered_frame_count != project.frames.size()
		or _rendered_layer_count != project.layers.size()
		or drag_range_preview_active
		or project.selected_cels.size() != 1
		or project.selected_cels[0] != [project.current_frame, project.current_layer]
	):
		_refresh_timeline_selection_appearance()
		return

	var next_selected: Dictionary[Vector2i, bool] = {}
	var current_key := Vector2i(project.current_frame, project.current_layer)
	next_selected[current_key] = true
	var next_guide_frames: Dictionary[int, bool] = {}
	var next_guide_layers: Dictionary[int, bool] = {}
	next_guide_frames[project.current_frame] = true
	next_guide_layers[project.current_layer] = true
	var next_rows: Dictionary[int, bool] = {}
	var next_columns: Dictionary[int, bool] = {}
	# A header-originated range still includes its header when there is only
	# one frame (layer range) or one layer (frame range).
	if range_selection_source == RangeSelectionSource.LAYERS and project.frames.size() == 1:
		next_rows[project.current_layer] = true
	elif range_selection_source == RangeSelectionSource.FRAMES and project.layers.size() == 1:
		next_columns[project.current_frame] = true

	var cells_to_refresh: Dictionary[Vector2i, bool] = {}
	var frame_headers_to_refresh: Dictionary[int, bool] = {}
	var layer_headers_to_refresh: Dictionary[int, bool] = {}
	for key in _rendered_selected_cels:
		cells_to_refresh[key] = true
	cells_to_refresh[current_key] = true

	# Only the rows/columns whose guide membership changed need to be
	# restyled. For ordinary playback in the same layer, this is two columns
	# of cel buttons, rather than the entire timeline.
	for frame_index in _rendered_guide_frames:
		frame_headers_to_refresh[frame_index] = true
		if not next_guide_frames.has(frame_index):
			for layer_index in project.layers.size():
				cells_to_refresh[Vector2i(frame_index, layer_index)] = true
	for frame_index in next_guide_frames:
		frame_headers_to_refresh[frame_index] = true
		if not _rendered_guide_frames.has(frame_index):
			for layer_index in project.layers.size():
				cells_to_refresh[Vector2i(frame_index, layer_index)] = true
	for layer_index in _rendered_guide_layers:
		layer_headers_to_refresh[layer_index] = true
		if not next_guide_layers.has(layer_index):
			for frame_index in project.frames.size():
				cells_to_refresh[Vector2i(frame_index, layer_index)] = true
	for layer_index in next_guide_layers:
		layer_headers_to_refresh[layer_index] = true
		if not _rendered_guide_layers.has(layer_index):
			for frame_index in project.frames.size():
				cells_to_refresh[Vector2i(frame_index, layer_index)] = true

	# Old header ranges might have been selected before playback began.
	# Update their neighbors too, so the 1px perimeter joins correctly.
	for frame_index in _rendered_selected_columns:
		for neighbor in range(frame_index - 1, frame_index + 2):
			frame_headers_to_refresh[neighbor] = true
	for frame_index in next_columns:
		for neighbor in range(frame_index - 1, frame_index + 2):
			frame_headers_to_refresh[neighbor] = true
	for layer_index in _rendered_selected_rows:
		for neighbor in range(layer_index - 1, layer_index + 2):
			layer_headers_to_refresh[neighbor] = true
	for layer_index in next_rows:
		for neighbor in range(layer_index - 1, layer_index + 2):
			layer_headers_to_refresh[neighbor] = true

	range_guide_frames = next_guide_frames
	range_guide_layers = next_guide_layers
	for frame_index in frame_headers_to_refresh:
		if frame_index < 0 or frame_index >= frame_hbox.get_child_count():
			continue
		var frame_button := frame_hbox.get_child(frame_index) as Button
		_set_header_selection_style(
			frame_button, next_guide_frames.has(frame_index),
			next_columns.has(frame_index), false,
			next_columns.has(frame_index - 1),
			next_columns.has(frame_index + 1), true
		)
	for layer_index in layer_headers_to_refresh:
		if layer_index < 0 or layer_index >= project.layers.size():
			continue
		var row_index: int = project.layers.size() - layer_index - 1
		var layer_button = layer_vbox.get_child(row_index)
		var active := next_guide_layers.has(layer_index)
		var in_range := next_rows.has(layer_index)
		_set_header_selection_style(
			layer_button.main_button, active, in_range, true,
			next_rows.has(layer_index + 1),
			next_rows.has(layer_index - 1), false
		)
		layer_button.z_index = 1 if active or in_range else 0

	for key in cells_to_refresh:
		var cel_row_index: int = project.layers.size() - 1 - key.y
		if cel_row_index < 0 or cel_row_index >= cel_vbox.get_child_count():
			continue
		var cel_hbox = cel_vbox.get_child(cel_row_index)
		if key.x < 0 or key.x >= cel_hbox.get_child_count():
			continue
		var cel_button = cel_hbox.get_child(key.x)
		cel_button.button_pressed = next_selected.has(key)
		cel_button.cel_switched()

	_rendered_selected_cels = next_selected
	_rendered_guide_frames = next_guide_frames
	_rendered_guide_layers = next_guide_layers
	_rendered_selected_rows = next_rows
	_rendered_selected_columns = next_columns


## Render the active row, active column and timeline range independently.
## Ranges started from the layer/frame header also include that header inside
## the single outline, as Aseprite does.
func _refresh_timeline_selection_appearance() -> void:
	var project := Global.current_project
	var selected: Dictionary[Vector2i, bool] = {}
	var display_cels: Array = get_displayed_selected_cels()
	var display_source: int = (
		drag_range_preview_source if drag_range_preview_active else range_selection_source
	)
	for cel_index in display_cels:
		var frame_index: int = cel_index[0]
		var layer_index: int = cel_index[1]
		selected[Vector2i(frame_index, layer_index)] = true
	# Aseprite's range-selection guides differ from selecting a full
	# header row/column. A cel rectangle highlights *all* intersecting
	# layer and frame headers; a layer-header range highlights its rows
	# plus the currently editable frame, and vice versa for frame headers.
	range_guide_layers.clear()
	range_guide_frames.clear()
	match display_source:
		RangeSelectionSource.CELLS:
			for cel_index in display_cels:
				range_guide_frames[int(cel_index[0])] = true
				range_guide_layers[int(cel_index[1])] = true
		RangeSelectionSource.LAYERS:
			for cel_index in display_cels:
				range_guide_layers[int(cel_index[1])] = true
		RangeSelectionSource.FRAMES:
			for cel_index in display_cels:
				range_guide_frames[int(cel_index[0])] = true
	# Preserve the active editing position on the axis not included in
	# a header range, and when no range has been selected.
	if display_source == RangeSelectionSource.LAYERS or range_guide_frames.is_empty():
		range_guide_frames[project.current_frame] = true
	if display_source == RangeSelectionSource.FRAMES or range_guide_layers.is_empty():
		range_guide_layers[project.current_layer] = true
	var selected_rows: Dictionary[int, bool] = {}
	var selected_columns: Dictionary[int, bool] = {}
	if display_source == RangeSelectionSource.LAYERS:
		for layer_index in project.layers.size():
			var complete := true
			for frame_index in project.frames.size():
				if not selected.has(Vector2i(frame_index, layer_index)):
					complete = false
					break
			if complete:
				selected_rows[layer_index] = true
	elif display_source == RangeSelectionSource.FRAMES:
		for frame_index in project.frames.size():
			var complete := true
			for layer_index in project.layers.size():
				if not selected.has(Vector2i(frame_index, layer_index)):
					complete = false
					break
			if complete:
				selected_columns[frame_index] = true

	for frame_button in frame_hbox.get_children():
		var f: int = frame_button.frame
		var is_range := selected_columns.has(f)
		var active := range_guide_frames.has(f)
		_set_header_selection_style(
			frame_button, active, is_range, false,
			selected_columns.has(f - 1), selected_columns.has(f + 1), true
		)
	for layer_button in layer_vbox.get_children():
		var l: int = layer_button.layer_index
		var is_range := selected_rows.has(l)
		var active := range_guide_layers.has(l)
		_set_header_selection_style(
			layer_button.main_button, active, is_range, true,
			selected_rows.has(l + 1), selected_rows.has(l - 1), false
		)
		layer_button.z_index = 1 if active or is_range else 0
	for cel_hbox in cel_vbox.get_children():
		for cel_button in cel_hbox.get_children():
			cel_button.button_pressed = selected.has(Vector2i(cel_button.frame, cel_button.layer))
			cel_button.cel_switched()

	# Remember exactly what was drawn so playback can update only the differences.
	_rendered_selected_cels = selected.duplicate()
	_rendered_guide_frames = range_guide_frames.duplicate()
	_rendered_guide_layers = range_guide_layers.duplicate()
	_rendered_selected_rows = selected_rows.duplicate()
	_rendered_selected_columns = selected_columns.duplicate()
	_rendered_project = project
	_rendered_frame_count = project.frames.size()
	_rendered_layer_count = project.layers.size()
	_timeline_selection_cache_valid = true


func _set_header_selection_style(
	button: Button,
	active: bool,
	in_range: bool,
	is_layer_header: bool,
	selected_before: bool,
	selected_after: bool,
	is_frame_header: bool
) -> void:
	var was_custom := button.has_theme_stylebox_override(&"hover_pressed")
	button.button_pressed = active or in_range
	button.z_index = 1 if button.button_pressed else 0
	if not button.button_pressed:
		if was_custom:
			button.remove_theme_stylebox_override(&"hover_pressed")
			if is_frame_header and button.has_method("apply_compact_layout"):
				button.call("apply_compact_layout", compact_timeline)
			else:
				button.remove_theme_stylebox_override(&"pressed")
		return
	var theme := Global.control.theme
	var source := theme.get_stylebox(&"pressed", &"LayerFrameButton")
	# LayerFrameButton only defines a pressed style of its own. Its normal
	# style is inherited through CelButton by the Control theme-variation
	# resolver; Theme.get_stylebox() does not resolve that inheritance. Read
	# CelButton explicitly instead of silently failing and showing the
	# lavender fallback pressed style from the regular Button theme.
	var normal := theme.get_stylebox(&"normal", &"CelButton")
	if not source is StyleBoxFlat or not normal is StyleBoxFlat:
		return
	var style := source.duplicate() as StyleBoxFlat
	style.bg_color = (normal as StyleBoxFlat).bg_color.lerp(ACTIVE_GUIDE_COLOR, 0.75)
	style.border_width_left = 0
	style.border_width_right = 0
	style.border_width_top = 0
	style.border_width_bottom = 0
	if in_range:
		style.border_color = RANGE_OUTLINE_COLOR
		if is_layer_header:
			style.border_width_left = 1
			style.border_width_top = 0 if selected_before else 1
			style.border_width_bottom = 0 if selected_after else 1
		else:
			style.border_width_top = 1
			style.border_width_left = 0 if selected_before else 1
			style.border_width_right = 0 if selected_after else 1
	# Preserve compact 2-digit frame labels while overriding the active style.
	if is_frame_header and compact_timeline:
		style.content_margin_left = 1.0
		style.content_margin_right = 1.0
	button.add_theme_stylebox_override(&"pressed", style)
	button.add_theme_stylebox_override(&"hover_pressed", style)

func _cel_switched() -> void:
	var benchmark_start_us := Time.get_ticks_usec() if benchmark_recording else 0
	if is_animation_running and not benchmark_baseline_mode:
		_refresh_timeline_playback_appearance()
	else:
		_refresh_timeline_selection_appearance()
	for connection in get_incoming_connections():
		if connection.callable == _on_layer_keyframe_changed:
			connection.signal.disconnect(_on_layer_keyframe_changed)
	_toggle_frame_buttons()
	_toggle_layer_buttons()
	_fill_blend_modes_option_button()
	_update_layer_settings_ui(true)
	var project := Global.current_project
	frame_scroll_container.ensure_control_visible(frame_hbox.get_child(project.current_frame))
	var layer_button_index := project.layers.size() - project.current_layer - 1
	timeline_scroll.ensure_control_visible(layer_vbox.get_child(layer_button_index))
	var layer := project.layers[project.current_layer]
	layer.keyframe_set.connect(_on_layer_keyframe_changed)
	layer.keyframe_unset.connect(_on_layer_keyframe_changed)
	if benchmark_recording:
		_benchmark_timeline_us += Time.get_ticks_usec() - benchmark_start_us
		_benchmark_timeline_samples += 1


func _update_layer_settings_ui(animate_opacity := false) -> void:
	var project := Global.current_project
	var layer := project.layers[project.current_layer]
	# Temporarily disconnect it in order to prevent layer opacity changing
	# on different layers, or while undoing.
	opacity_slider.value_changed.disconnect(_on_opacity_slider_value_changed)
	var opacity := layer.opacity
	var animated_opacity := layer.get_opacity(project.current_frame)
	if animate_opacity:
		opacity = animated_opacity
		layer.opacity = opacity
		ShaderLoader.get_proper_keyframe_texture(opacity_keyframe_button, layer, "opacity")
		opacity_keyframe_button.self_modulate = Color.WHITE
	else:
		if is_equal_approx(opacity, animated_opacity):
			opacity_keyframe_button.self_modulate = Color.WHITE
		else:
			opacity_keyframe_button.self_modulate = Color.ORANGE
	opacity_slider.value = opacity * 100
	opacity_slider.value_changed.connect(_on_opacity_slider_value_changed)
	var blend_mode_index := blend_modes_button.get_item_index(layer.blend_mode)
	blend_modes_button.selected = blend_mode_index


## Update the layer indices and layer/cel buttons
func _update_layer_ui() -> void:
	var layers := Global.current_project.layers
	for l in layers.size():
		layers[l].index = l
		layer_vbox.get_child(layers.size() - 1 - l).layer_index = l
		update_cel_button_ui(l)
	_refresh_timeline_selection_appearance()


func _update_frame_ui() -> void:
	var project := Global.current_project
	for f in project.frames.size():  # Update the frames and frame buttons
		frame_hbox.get_child(f).frame = f
		frame_hbox.get_child(f).text = str(f + 1)
		# Frame indices can shift on insert/remove/move; refresh compact labels.
		frame_hbox.get_child(f).apply_compact_layout(compact_timeline)

	for l in project.layers.size():  # Update the cel buttons
		update_cel_button_ui(l)
	set_timeline_first_and_last_frames()
	_refresh_timeline_selection_appearance()


func update_cel_button_ui(layer_index: int) -> void:
	var project := Global.current_project
	var cel_hbox: HBoxContainer = cel_vbox.get_child(project.layers.size() - 1 - layer_index)
	for f in project.frames.size():
		cel_hbox.get_child(f).layer = layer_index
		cel_hbox.get_child(f).frame = f
		cel_hbox.get_child(f).button_setup()


## Needed for the keyframe button to update visually with undo/redo.
func _on_layer_keyframe_changed(param_name: String) -> void:
	if param_name == "opacity":
		_update_layer_settings_ui(true)


func _on_animation_tags_changed() -> void:
	var project := Global.current_project
	for child in tag_container.get_children():
		child.queue_free()

	for tag in project.animation_tags:
		var tag_c := ANIMATION_TAG_TSCN.instantiate()
		tag_c.tag = tag
		tag_container.add_child(tag_c)
		var tag_position := tag_container.get_child_count() - 1
		tag_container.move_child(tag_c, tag_position)

	set_timeline_first_and_last_frames()


## This is useful in case tags get modified DURING the animation is playing
## otherwise, this code is useless in this context, since these values are being set
## when the play buttons get pressed anyway
func set_timeline_first_and_last_frames() -> void:
	calculate_start_end(Global.current_project)
	_refresh_playback_range_controls()


func _toggle_frame_buttons() -> void:
	var project := Global.current_project
	Global.disable_button(delete_frame, project.frames.size() == 1)
	Global.disable_button(move_frame_left, project.current_frame == 0)
	Global.disable_button(move_frame_right, project.current_frame == project.frames.size() - 1)


func _toggle_layer_buttons() -> void:
	var project := Global.current_project
	if project.layers.is_empty() or project.current_layer >= project.layers.size():
		return
	var layer := project.layers[project.current_layer]
	var child_count := layer.get_child_count(true)

	Global.disable_button(
		remove_layer, layer.is_locked_in_hierarchy() or project.layers.size() == child_count + 1
	)
	Global.disable_button(move_up_layer, project.current_layer == project.layers.size() - 1)
	Global.disable_button(
		move_down_layer,
		project.current_layer == child_count and not is_instance_valid(layer.parent)
	)
	var below_layer: BaseLayer = null
	if project.current_layer - 1 >= 0:
		below_layer = project.layers[project.current_layer - 1]
	var is_place_only_tilemap := (
		below_layer is LayerTileMap and (below_layer as LayerTileMap).place_only_mode
	)
	Global.disable_button(
		merge_down_layer,
		(
			project.current_layer == child_count
			or layer is GroupLayer
			or layer is AudioLayer
			or is_place_only_tilemap
			or below_layer is GroupLayer
			or below_layer is Layer3D
			or below_layer is AudioLayer
		)
	)


func project_changed() -> void:
	range_selection_source = RangeSelectionSource.CELLS
	var project := Global.current_project
	fps_spinbox.value = project.fps
	_toggle_frame_buttons()
	_toggle_layer_buttons()
	# These must be removed from tree immediately to not mess up the indices of
	# the new buttons, so use either free or queue_free + parent.remove_child
	for layer_button in layer_vbox.get_children():
		layer_button.free()
	for frame_button in frame_hbox.get_children():
		frame_button.free()
	for cel_hbox in cel_vbox.get_children():
		cel_hbox.free()

	# Rebuilding UI for a loaded or switched project must not overwrite
	# GroupLayer.expanded values restored from the project file.
	for i in project.layers.size():
		project_layer_added(i, false)
	for f in project.frames.size():
		var button := FRAME_BUTTON_TSCN.instantiate() as Button
		button.frame = f
		frame_hbox.add_child(button)

	_refresh_timeline_selection_appearance()
	calculate_start_end(project)
	_refresh_playback_range_controls()
	_refresh_playback_range_geometry()
	# Because we are re-creating the nodes, we need to wait one frame in order to call
	# ensure_control_visible. If waiting wasn't needed, this piece of code wouldn't be needed
	# anyway, since _cel_switched already calls ensure_control_visible.
	await get_tree().process_frame
	if project != Global.current_project:
		# Needed in case we load multiple projects at once.
		return
	frame_scroll_container.ensure_control_visible(frame_hbox.get_child(project.current_frame))
	var layer_index := project.layers.size() - project.current_layer - 1
	timeline_scroll.ensure_control_visible.call_deferred(layer_vbox.get_child(layer_index))


func project_frame_added(frame: int) -> void:
	var project := Global.current_project
	var button := FRAME_BUTTON_TSCN.instantiate() as Button
	button.frame = frame
	frame_hbox.add_child(button)
	frame_hbox.move_child(button, frame)
	var layer := cel_vbox.get_child_count() - 1
	for cel_hbox in cel_vbox.get_children():
		var cel_button := project.frames[frame].cels[layer].instantiate_cel_button()
		cel_button.frame = frame
		cel_button.layer = layer
		cel_hbox.add_child(cel_button)
		cel_hbox.move_child(cel_button, frame)
		layer -= 1
	_refresh_timeline_selection_appearance()
	set_timeline_first_and_last_frames()
	await get_tree().process_frame
	frame_scroll_container.ensure_control_visible(button)


func project_frame_removed(frame: int) -> void:
	frame_hbox.get_child(frame).queue_free()
	frame_hbox.remove_child(frame_hbox.get_child(frame))
	for cel_hbox in cel_vbox.get_children():
		cel_hbox.get_child(frame).free()
	set_timeline_first_and_last_frames()


## A newly added or moved layer should reveal its parent group, but
## reconstructing a saved project's timeline must preserve its collapsed groups.
func project_layer_added(layer_index: int, expand_parents := true) -> void:
	var project := Global.current_project
	var layer := project.layers[layer_index]
	var layer_button := layer.instantiate_layer_button() as LayerButton
	layer_button.layer_index = layer_index
	if layer.name == "":
		layer.set_name_to_default(project.layers.size())

	var cel_hbox := HBoxContainer.new()
	cel_hbox.add_theme_constant_override("separation", 0)
	for f in project.frames.size():
		var cel_button := project.frames[f].cels[layer_index].instantiate_cel_button()
		cel_button.frame = f
		cel_button.layer = layer_index
		cel_hbox.add_child(cel_button)

	layer_vbox.add_child(layer_button)
	var count := layer_vbox.get_child_count()
	layer_vbox.move_child(layer_button, count - 1 - layer_index)
	cel_vbox.add_child(cel_hbox)
	cel_vbox.move_child(cel_hbox, count - 1 - layer_index)
	if expand_parents:
		for ancestor in layer.get_ancestors():
			ancestor.expanded = true
	update_layer_expanded_status.call_deferred()
	update_global_layer_buttons()
	# project_changed() constructs layers before frame header buttons exist.
	if frame_hbox.get_child_count() == project.frames.size():
		_refresh_timeline_selection_appearance()
	await get_tree().process_frame
	if not is_instance_valid(layer_button):
		return
	timeline_scroll.ensure_control_visible(layer_button)


func project_layer_removed(layer_index: int) -> void:
	var count := layer_vbox.get_child_count()
	var layer_button := layer_vbox.get_child(count - 1 - layer_index)
	layer_button.free()
	var cel_hbox := cel_vbox.get_child(count - 1 - layer_index)
	cel_hbox.free()
	update_global_layer_buttons()


func project_cel_added(frame: int, layer: int) -> void:
	var cel_hbox := cel_vbox.get_child(cel_vbox.get_child_count() - 1 - layer)
	var cel_button := Global.current_project.frames[frame].cels[layer].instantiate_cel_button()
	cel_button.frame = frame
	cel_button.layer = layer
	cel_hbox.add_child(cel_button)
	cel_hbox.move_child(cel_button, frame)
	_refresh_timeline_selection_appearance()


func project_cel_removed(frame: int, layer: int) -> void:
	var cel_hbox := cel_vbox.get_child(cel_vbox.get_child_count() - 1 - layer)
	cel_hbox.get_child(frame).queue_free()
	cel_hbox.remove_child(cel_hbox.get_child(frame))


func _on_cel_size_slider_value_changed(value: float) -> void:
	if not compact_timeline and not _changing_compact_mode:
		cel_size = int(value)


func _on_onion_skinning_opacity_value_changed(value: float) -> void:
	var onion_skinning_opacity := value / 100.0
	Global.config_cache.set_value("timeline", "onion_skinning_opacity", onion_skinning_opacity)
	for onion_skinning_node: Node2D in get_tree().get_nodes_in_group("canvas_onion_skinning"):
		onion_skinning_node.opacity = onion_skinning_opacity
		onion_skinning_node.queue_redraw()


func _on_global_visibility_button_pressed() -> void:
	var project = Global.current_project
	if Global.layer_visibility_undoable:
		project.undo_redo.create_action("Change Layer Visibility")

	var layer_visible := !global_layer_visibility
	var mandatory_update := PackedInt32Array()
	for layer_button: LayerButton in layer_vbox.get_children():
		var layer: BaseLayer = Global.current_project.layers[layer_button.layer_index]
		if layer.parent == null and layer.visible != layer_visible:
			mandatory_update.append(layer.index)
			if Global.layer_visibility_undoable:
				project.undo_redo.add_do_property(layer, "visible", layer_visible)
				project.undo_redo.add_undo_property(layer, "visible", layer.visible)
			else:
				layer.visible = layer_visible

	# Multiple layers need to be redrawn
	if Global.layer_visibility_undoable:
		project.undo_redo.add_do_property(
			Global.canvas, "mandatory_update_layers", mandatory_update
		)
		project.undo_redo.add_undo_property(
			Global.canvas, "mandatory_update_layers", mandatory_update
		)

		project.undo_redo.add_do_method(update_global_layer_buttons)
		project.undo_redo.add_undo_method(update_global_layer_buttons)
		project.undo_redo.add_do_method(_toggle_layer_buttons)
		project.undo_redo.add_undo_method(_toggle_layer_buttons)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))

		project.undo_redo.commit_action()
	else:
		Global.canvas.mandatory_update_layers = mandatory_update
		update_global_layer_buttons()
		_toggle_layer_buttons()


func _on_global_lock_button_pressed() -> void:
	var project = Global.current_project
	var locked := !global_layer_lock
	if Global.layer_locking_undoable:
		project.undo_redo.create_action("Change Layer Locked Status")

		for layer_button: LayerButton in layer_vbox.get_children():
			var layer: BaseLayer = Global.current_project.layers[layer_button.layer_index]
			if layer.parent == null and layer.locked != locked:
				project.undo_redo.add_do_property(layer, "locked", locked)
				project.undo_redo.add_undo_property(layer, "locked", layer.locked)

		project.undo_redo.add_do_method(update_global_layer_buttons)
		project.undo_redo.add_undo_method(update_global_layer_buttons)
		project.undo_redo.add_do_method(_toggle_layer_buttons)
		project.undo_redo.add_undo_method(_toggle_layer_buttons)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.commit_action()
	else:
		for layer_button: LayerButton in layer_vbox.get_children():
			var layer: BaseLayer = Global.current_project.layers[layer_button.layer_index]
			if layer.parent == null and layer.locked != locked:
				layer.locked = locked
		update_global_layer_buttons()
		_toggle_layer_buttons()


func _draw_clear_visibility_references_icon() -> void:
	LayerButton.draw_visibility_reference_icon(clear_visibility_references_button, true, true)


func _draw_clear_anywhere_clip_references_icon() -> void:
	LayerButton.draw_anywhere_clip_reference_icon(clear_anywhere_clip_references_button, true, true)


func _on_clear_visibility_references_button_pressed() -> void:
	Global.control.call("clear_target_visibility_references")


func _on_clear_anywhere_clip_references_button_pressed() -> void:
	Global.control.call("clear_anywhere_clip_references")


func _on_global_expand_button_pressed() -> void:
	var expand := !global_layer_expand
	for layer_button: LayerButton in layer_vbox.get_children():
		var layer: BaseLayer = Global.current_project.layers[layer_button.layer_index]
		if layer.parent == null and layer is GroupLayer and layer.expanded != expand:
			layer_button.expand_button.pressed.emit()


func update_global_layer_buttons() -> void:
	global_layer_visibility = false
	global_layer_lock = true
	global_layer_expand = true
	for layer: BaseLayer in Global.current_project.layers:
		if layer.parent == null:
			if layer.visible:
				global_layer_visibility = true
			if not layer.locked:
				global_layer_lock = false
			if layer is GroupLayer and not layer.expanded:
				global_layer_expand = false
			if global_layer_visibility and not global_layer_lock and not global_layer_expand:
				break
	if global_layer_visibility:
		Global.change_button_texturerect(%GlobalVisibilityButton.get_child(0), "layer_visible.png")
	else:
		Global.change_button_texturerect(
			%GlobalVisibilityButton.get_child(0), "layer_invisible.png"
		)
	if global_layer_lock:
		Global.change_button_texturerect(%GlobalLockButton.get_child(0), "lock.png")
	else:
		Global.change_button_texturerect(%GlobalLockButton.get_child(0), "unlock.png")
	if global_layer_expand:
		Global.change_button_texturerect(%GlobalExpandButton.get_child(0), "group_expanded.png")
	else:
		Global.change_button_texturerect(%GlobalExpandButton.get_child(0), "group_collapsed.png")


func _on_layer_frame_h_split_dragged(offset: int) -> void:
	if layer_frame_header_h_split.split_offset != offset:
		layer_frame_header_h_split.split_offset = offset
	if layer_frame_h_split.split_offset != offset:
		layer_frame_h_split.split_offset = offset


func _on_keyframe_timeline_button_pressed() -> void:
	var keyframe_timeline_enabled := not keyframe_timeline.visible
	keyframe_timeline.visible = keyframe_timeline_enabled
	tag_scroll_container.visible = not keyframe_timeline_enabled
	playback_range_scroll.visible = not keyframe_timeline_enabled
	layer_frame_header_h_split.get_parent().visible = not keyframe_timeline_enabled
	frame_scroll_container.get_parent().visible = not keyframe_timeline_enabled
	var texture_button: TextureRect = keyframe_timeline_button.get_child(0)
	if keyframe_timeline_enabled:
		Global.change_button_texturerect(texture_button, "keyframe_based_timeline_button.png")
	else:
		Global.change_button_texturerect(texture_button, "cel_based_timeline_button.png")
