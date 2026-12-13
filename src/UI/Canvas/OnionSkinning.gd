extends Node2D

enum { PAST, FUTURE }

var type := PAST
var opacity := 0.6
var blue_red_color := Color.BLUE
var rate := Global.onion_skinning_past_rate

@onready var canvas := get_parent() as Canvas


func _ready() -> void:
	Global.cel_switched.connect(queue_redraw)
	Global.project_switched.connect(queue_redraw)


func _draw() -> void:
	var project := Global.current_project
	if !Global.onion_skinning:
		return
	rate = Global.onion_skinning_past_rate if type == PAST else Global.onion_skinning_future_rate
	if rate <= 0:
		return

	var color := blue_red_color if Global.onion_skinning_blue_red else Color.WHITE
	var position_tmp := position
	var scale_tmp := scale
	if Global.mirror_view:
		position_tmp.x += project.size.x
		scale_tmp.x = -1
	draw_set_transform(position_tmp, rotation, scale_tmp)

	# Count only non-ignored frames toward the requested number of ghosts.
	var direction := 1 if type == FUTURE else -1
	var change := project.current_frame + direction
	var distance := 0
	var layers_to_draw: Array[int] = []
	if Global.onion_skinning_current_layer_only:
		if project.current_layer >= 0 and project.current_layer < project.layers.size():
			layers_to_draw.append(project.current_layer)
	else:
		for layer_index in project.layers.size():
			layers_to_draw.append(layer_index)

	while change >= 0 and change < project.frames.size() and distance < rate:
		var previous_or_next := project.frames[change]
		change += direction
		if previous_or_next.playback_ignored:
			continue
		distance += 1
		color.a = opacity / distance
		for layer_index in layers_to_draw:
			var layer := project.layers[layer_index]
			if layer.is_visible_in_hierarchy() and not layer.ignore_onion:
				var cel := previous_or_next.cels[layer_index]
				draw_texture(cel.image_texture, cel.offset, color)
	draw_set_transform(position, rotation, scale)
