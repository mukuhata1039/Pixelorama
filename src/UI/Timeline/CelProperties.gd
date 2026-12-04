extends AcceptDialog

var cel_indices: Array

@onready var frame_num := $GridContainer/FrameNum as Label
@onready var layer_num := $GridContainer/LayerNum as Label
@onready var opacity_slider := $GridContainer/OpacitySlider as ValueSlider
@onready var z_index_slider := $GridContainer/ZIndexSlider as ValueSlider
@onready var user_data_text_edit := $GridContainer/UserDataTextEdit as TextEdit
@onready var ui_color_picker_button := $GridContainer/UIColorPickerButton as ColorPickerButton


func _on_visibility_changed() -> void:
	if cel_indices.size() == 0:
		return
	Global.dialog_open(visible)
	var first_cel := Global.current_project.frames[cel_indices[0][0]].cels[cel_indices[0][1]]
	if visible:
		var first_layer := Global.current_project.layers[cel_indices[0][1]]
		if cel_indices.size() == 1:
			frame_num.text = str(cel_indices[0][0] + 1)
			layer_num.text = first_layer.name
		else:
			var last_layer := Global.current_project.layers[cel_indices[-1][1]]
			frame_num.text = "[%s...%s]" % [cel_indices[0][0] + 1, cel_indices[-1][0] + 1]
			layer_num.text = "[%s...%s]" % [first_layer.name, last_layer.name]
		opacity_slider.value = first_cel.opacity * 100.0
		z_index_slider.value = first_cel.z_index
		user_data_text_edit.text = first_cel.user_data
		ui_color_picker_button.color = first_cel.ui_color
		get_tree().set_group(&"VisualCels", "visible", first_layer is not AudioLayer)
	else:
		cel_indices = []


func _on_opacity_slider_value_changed(value: float) -> void:
	if cel_indices.size() == 0:
		return
	if Global.cel_opacity_undoable:
		var project: Project = Global.current_project
		project.undo_redo.create_action("Change Cel Opacity", UndoRedo.MergeMode.MERGE_ENDS)
		for cel_index in cel_indices:
			var cel := Global.current_project.frames[cel_index[0]].cels[cel_index[1]]
			project.undo_redo.add_do_property(cel, "opacity", value / 100.0)
			project.undo_redo.add_undo_property(cel, "opacity", cel.opacity)
		project.undo_redo.add_do_property(Global.canvas, "update_all_layers", true)
		project.undo_redo.add_undo_property(Global.canvas, "update_all_layers", true)
		project.undo_redo.add_do_method(Global.canvas.queue_redraw)
		project.undo_redo.add_undo_method(Global.canvas.queue_redraw)
		project.undo_redo.add_do_method(Global.undo_or_redo.bind(false))
		project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true))
		project.undo_redo.commit_action()
	else:
		for cel_index in cel_indices:
			var cel := Global.current_project.frames[cel_index[0]].cels[cel_index[1]]
			cel.opacity = value / 100.0
		Global.canvas.update_all_layers = true
		Global.canvas.queue_redraw()


func _on_z_index_slider_value_changed(value: float) -> void:
	if cel_indices.size() == 0:
		return
	for cel_index in cel_indices:
		var cel := Global.current_project.frames[cel_index[0]].cels[cel_index[1]]
		cel.z_index = value
	Global.current_project.order_layers()
	Global.canvas.update_all_layers = true
	Global.canvas.queue_redraw()


func _on_user_data_text_edit_text_changed() -> void:
	for cel_index in cel_indices:
		var cel := Global.current_project.frames[cel_index[0]].cels[cel_index[1]]
		cel.user_data = user_data_text_edit.text


func _on_ui_color_picker_button_color_changed(color: Color) -> void:
	var project := Global.current_project
	var targets: Array = []
	var seen := {}
	for coord in cel_indices:
		var base_layer := project.layers[coord[1]]
		var candidates: Array[BaseLayer] = [base_layer]
		if base_layer is GroupLayer:
			candidates = base_layer.get_children(true)
		for candidate in candidates:
			if candidate is GroupLayer:
				continue
			var key := Vector2i(coord[0], candidate.index)
			if not seen.has(key):
				seen[key] = true
				targets.append(project.frames[key.x].cels[key.y])
	if targets.is_empty():
		return
	project.undo_redo.create_action("Set Cel Color")
	for target in targets:
		project.undo_redo.add_do_property(target, "ui_color", color)
		project.undo_redo.add_undo_property(target, "ui_color", target.ui_color)
	project.undo_redo.add_do_method(Global.undo_or_redo.bind(false, -1, -1, project))
	project.undo_redo.add_undo_method(Global.undo_or_redo.bind(true, -1, -1, project))
	project.undo_redo.commit_action()
