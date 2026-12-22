@tool
extends EditorPlugin

const TABLE := "moon_save/debug_table"
const SECTION := "moon_save/section_key"
const DEFAULT_TABLE := "res://.godot/save_override.cfg"
const META := &"_moon_save_debug_node"

var inspector := SaveInspector.new()
var dirty := true
var last_export: Array = []
var elapsed := 0.0

class SaveToggle extends CheckBox:
	var node: Node

	func _process(_delta: float) -> void:
		var root := EditorInterface.get_edited_scene_root()
		disabled = not (is_instance_valid(node) and root and (root == node or root.is_ancestor_of(node)))
		if not disabled:
			set_pressed_no_signal(root.get_meta(META, ^"") == root.get_path_to(node))

class SaveInspector extends EditorInspectorPlugin:
	signal choose(node: Node, enabled: bool)

	func _can_handle(object: Object) -> bool:
		return object is Node and handles_save(object)

	static func handles_save(node: Node) -> bool:
		return node.has_method(&"ExportConfig")

	func _parse_begin(object: Object) -> void:
		var node := object as Node
		var check := SaveToggle.new()
		check.node = node
		check.text = "Debug With This"
		check.tooltip_text = "Use this node's save values when running the edited scene."
		check.toggled.connect(func(enabled: bool): choose.emit(node, enabled))
		add_custom_control(check)

func _enter_tree() -> void:
	for key in [TABLE, SECTION]:
		var initial := DEFAULT_TABLE if key == TABLE else "save"
		if not ProjectSettings.has_setting(key):
			ProjectSettings.set_setting(key, initial)
		ProjectSettings.set_initial_value(key, initial)
		ProjectSettings.set_as_basic(key, true)
	ProjectSettings.add_property_info({"name": TABLE, "type": TYPE_STRING,
		"hint": PROPERTY_HINT_FILE, "hint_string": "*.cfg,*.ini"})
	add_inspector_plugin(inspector)
	inspector.choose.connect(_choose)
	get_tree().tree_changed.connect(_invalidate)
	scene_changed.connect(func(_root): _invalidate())

func _exit_tree() -> void:
	get_tree().tree_changed.disconnect(_invalidate)
	remove_inspector_plugin(inspector)

func _invalidate() -> void:
	dirty = true

func _choose(node: Node, enabled: bool) -> void:
	var root := EditorInterface.get_edited_scene_root()
	if not root or not (node == root or root.is_ancestor_of(node)):
		return
	var undo := get_undo_redo()
	undo.create_action("Select debug save", UndoRedo.MERGE_DISABLE, root)
	undo.add_do_method(root, "set_meta", META, root.get_path_to(node) if enabled else ^"")
	if root.has_meta(META):
		undo.add_undo_method(root, "set_meta", META, root.get_meta(META))
	else:
		undo.add_undo_method(root, "remove_meta", META)
	undo.commit_action()
	_sync()

func _process(delta: float) -> void:
	elapsed += delta
	if elapsed >= 0.3:
		elapsed = 0
		_sync()

func _build() -> bool:
	dirty = true
	return _sync(true)

func _sync(force := false) -> bool:
	var root := EditorInterface.get_edited_scene_root()
	if not root:
		return true
	if dirty and not root.has_meta(META):
		dirty = false
		var candidates: Array[Node] = []
		if SaveInspector.handles_save(root):
			candidates.append(root)
		for node in root.find_children("*", "Node", true, true):
			if SaveInspector.handles_save(node):
				candidates.append(node)
		if candidates.size() == 1:
			root.set_meta(META, root.get_path_to(candidates[0]))
			EditorInterface.mark_scene_as_unsaved()
	var path: NodePath = root.get_meta(META, ^"")
	var selected := root.get_node_or_null(path) if not path.is_empty() else null
	if selected and not SaveInspector.handles_save(selected):
		selected = null
	return _export(selected, ProjectSettings.get_setting(TABLE),
		ProjectSettings.get_setting(SECTION), force)

func _export(node: Node, file: String, section: String, force := false) -> bool:
	if file.is_empty() or section.is_empty():
		return true
	var values: ConfigFile = node.call(&"ExportConfig", section) if node else ConfigFile.new()
	var snapshot := [file, section, values.encode_to_text()]
	if not force and snapshot == last_export:
		return true
	last_export = snapshot
	var config := ConfigFile.new()
	var error := config.load(file)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		push_error("MoonSave cannot read %s: %s" % [file, error_string(error)])
		return false
	var before := config.encode_to_text()
	if config.has_section(section):
		config.erase_section(section)
	if values.has_section(section):
		for key in values.get_section_keys(section):
			config.set_value(section, key, values.get_value(section, key))
	if before != config.encode_to_text():
		error = config.save(file)
		if error != OK:
			push_error("MoonSave cannot write %s: %s" % [file, error_string(error)])
			return false
	return true
