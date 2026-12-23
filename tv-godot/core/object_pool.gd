class_name ObjectPool
extends RefCounted
## Pre-warmed generic Node pool for zero per-frame allocations on Mali 720p.

var _parent: Node = null
var _factory: Callable = Callable()
var _capacity: int = 0
var _recycle_oldest: bool = false
var _free: Array[Node] = []
var _active: Array[Node] = []


func setup(
	parent: Node,
	factory_callable: Callable,
	capacity: int,
	recycle_oldest: bool = false
) -> void:
	clear()
	_parent = parent
	_factory = factory_callable
	_capacity = maxi(capacity, 0)
	_recycle_oldest = recycle_oldest
	if not _factory.is_valid():
		return
	for _i: int in range(_capacity):
		var node: Node = _factory.call() as Node
		if node == null:
			continue
		if _parent != null and node.get_parent() == null:
			_parent.add_child(node)
		_set_node_active(node, false)
		_free.append(node)


func acquire() -> Node:
	var node: Node = null
	if not _free.is_empty():
		node = _free.pop_back()
	elif _recycle_oldest and not _active.is_empty():
		node = _active.pop_front()
		if node.has_method("on_pool_release"):
			node.call("on_pool_release")
	else:
		return null
	_active.append(node)
	_set_node_active(node, true)
	if node.has_method("on_pool_acquire"):
		node.call("on_pool_acquire")
	return node


func release(node: Node) -> void:
	if node == null:
		return
	var idx: int = _active.find(node)
	if idx == -1:
		return
	_active.remove_at(idx)
	if node.has_method("on_pool_release"):
		node.call("on_pool_release")
	_set_node_active(node, false)
	_free.append(node)


func release_all() -> void:
	while not _active.is_empty():
		var node: Node = _active.pop_back()
		if node.has_method("on_pool_release"):
			node.call("on_pool_release")
		_set_node_active(node, false)
		_free.append(node)


func active_count() -> int:
	return _active.size()


func free_count() -> int:
	return _free.size()


func capacity() -> int:
	return _capacity


func clear() -> void:
	for node: Node in _active:
		if is_instance_valid(node):
			node.queue_free()
	for node: Node in _free:
		if is_instance_valid(node):
			node.queue_free()
	_active.clear()
	_free.clear()


func _set_node_active(node: Node, active: bool) -> void:
	if "visible" in node:
		node.set("visible", active)
	node.set_process(active)
	node.set_physics_process(active)
