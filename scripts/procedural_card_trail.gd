extends Line2D
class_name ProceduralCardTrail

## 单条 Line2D 拖尾：每帧采样父节点的世界坐标记录轨迹点，自动老去并移除过期点。
## 挂载在 ProceduralCardTrailVfx 的 Trails 子节点下，每个实例对应一条视觉层
## （ShadowTrail / OuterTrail / InnerTrail），通过不同的 width、gradient、color 区分粗细和颜色。
##
## 关键机制：采样点以世界坐标记录，但 Line2D 的点在局部坐标系渲染。
## 因此每帧通过 _reset_global_transform() 将自身 global_position/global_rotation
## 归零，使局部坐标系与世界坐标系对齐，避免父节点位移被重复叠加。

## 一个采样点在拖尾上保留多久后被移除（秒）。
## 值越小拖尾越短（点更快过期），值越大拖尾越长。
## 与 fade_duration 配合：fade 时不再新增点，老点按此时间自然消散。
@export var point_duration := 0.72
## 相邻采样点的最小距离（像素）。
## 当锚点移动距离低于此值时不新增点，避免静止或低速时点过密造成视觉抖动。
@export var min_spawn_dist := 10.0
## 相邻采样点的最大距离（像素）。
## 当锚点移动距离超过此值时自动在两段间插值补点，避免高速移动时出现明显折线断裂。
## 值越小高速时拖尾越平滑，但点数增长越快。
@export var max_spawn_dist := 42.0
## 淡出时 modulate:a 从 1.0 渐隐到 0 的时长（秒）。
## 应大于 point_duration：先通过 _age_points 完成点移除（拖尾缩短），
## 剩余部分再逐渐变淡，实现"缩短 + 渐隐"的两段式消散。
@export var fade_duration := 1.0

## 采样锚点：读取其世界坐标作为拖尾轨迹的记录源。
## 默认为父节点（Trails 容器），而 Trails 跟随 ProceduralCardTrailVfx 移动，
## 因此拖尾实际跟随的是路径驱动节点的位置。
var _anchor: Node2D
## 与 Line2D 的 points 数组一一对应，记录每个点已经存在的时间（秒）。
## 超过 point_duration 的点会被从头部移除。
var _point_age: Array[float] = []
## 缓存最后一次写入的点坐标，用于距离判断，避免每帧都反查 Line2D 末尾点位置。
var _last_point_position := Vector2.ZERO
## 淡出标志：设为 true 后停止添加新点，已有点通过 _age_points 自然消散。
## 由 ProceduralCardTrailVfx.fade_out() 调用 start_fade() 设置。
var _fading := false
## 淡出已流逝时间（秒），用于驱动 modulate:a 线性渐隐。
## 每帧累加 delta，计算 alpha = 1.0 - _fade_elapsed / fade_duration。
var _fade_elapsed := 0.0


## 初始化：锚定父节点为采样源，连接可见性变化信号。
func _ready() -> void:
	_anchor = get_parent() as Node2D
	visibility_changed.connect(_on_visibility_changed)


## 每帧处理：重置世界变换 → 老去并移除过期点 → 采样新点（淡出时跳过采样，仅做老化 + 渐隐）。
func _process(delta: float) -> void:
	if _anchor == null:
		return

	var delta_f := float(delta)
	_reset_global_transform()
	_age_points(delta_f)
	if _fading:
		_fade_elapsed += delta_f
		modulate.a = clampf(1.0 - _fade_elapsed / fade_duration, 0.0, 1.0)
	else:
		_append_sample_points(_anchor.global_position, delta_f)


## 可见性变化回调：隐藏时暂停处理并清空所有历史点，
## 避免重新显示时拖尾残留旧轨迹导致视觉跳跃。
func _on_visibility_changed() -> void:
	process_mode = Node.PROCESS_MODE_INHERIT if visible else Node.PROCESS_MODE_DISABLED
	clear_points()
	_point_age.clear()
	_last_point_position = Vector2.ZERO


## 启动淡出：停止添加新点，同时 modulate:a 渐隐，已有点通过 _age_points 自然老化移除。
## 由 ProceduralCardTrailVfx.fade_out() 在淡出流程开始时调用。
func start_fade() -> void:
	_fading = true
	_fade_elapsed = 0.0


## 将自身的世界变换归零，使 Line2D 的局部坐标系 = 世界坐标系。
## 这样以世界坐标写入的点能正确渲染，不会被父节点的位移/旋转叠加。
## 每帧在 _age_points 之前调用，确保坐标系在采样前对齐。
func _reset_global_transform() -> void:
	global_position = Vector2.ZERO
	global_rotation = 0.0


## 给所有点统一加年龄，然后从头部移除超过 point_duration 的过期点。
## 从头部移除是因为点按时间顺序排列，最早的点最先过期。
## 安全校验：若外部调用了 Line2D.clear_points() 导致数组不同步，立即清理重建。
func _age_points(delta_f: float) -> void:
	# 安全校验：如果外部调用了 Line2D.clear_points()，同步清理 _point_age。
	if _point_age.size() != get_point_count():
		_point_age.clear()
		_last_point_position = Vector2.ZERO
		return

	for index in range(_point_age.size()):
		_point_age[index] += delta_f

	while not _point_age.is_empty() and _point_age[0] > point_duration:
		remove_point(0)
		_point_age.remove_at(0)


## 采样决策：根据当前锚点位置与最后记录点的距离决定是否新增采样点。
## - 距离 < min_spawn_dist：不新增，避免点过密。
## - 距离 > max_spawn_dist：先插值补点再新增，避免高速时断裂。
## - 其他情况：直接新增。
func _append_sample_points(point_pos: Vector2, delta_f: float) -> void:
	var point_count := get_point_count()
	if point_count == 0:
		_append_point(point_pos, 0.0)
		return

	var distance := point_pos.distance_to(_last_point_position)
	if distance < min_spawn_dist:
		return

	if point_count > 2 and distance > max_spawn_dist:
		_append_interpolated_points(point_pos, distance, delta_f, point_count)

	_append_point(point_pos, 0.0)


## 高速移动时的插值补点：利用最近两段轨迹做近似平滑插值，
## 避免高速拐弯时只出现生硬折线。
## 在 last_point 和 point_pos 之间按 max_spawn_dist 间距插入中间点。
## 使用两段 lerp 组合产生近似二次曲线的平滑路径，ratio 从 0.5 开始渐增让插值点偏向新位置。
func _append_interpolated_points(point_pos: Vector2,\
distance: float, delta_f: float, point_count: int) -> void:

	var second_last_point := get_point_position(point_count - 2)
	var last_point := get_point_position(point_count - 1)
	var sample_distance := max_spawn_dist
	while sample_distance < distance - min_spawn_dist:
		# ratio 从 0.5 开始渐增，让插值点偏向新位置，曲线更平滑。
		var ratio := 0.5 + sample_distance / distance * 0.5
		# 两段 lerp 组合产生近似二次曲线的平滑路径。
		var curve_start := second_last_point.lerp(last_point, ratio)
		var curve_end := last_point.lerp(point_pos, ratio)
		_append_point(curve_start.lerp(curve_end, ratio), delta_f * ratio)
		sample_distance += max_spawn_dist


## 统一写入点和年龄，保持 Line2D 的 points 数组与 _point_age 数组始终同步。
## [param point_pos] 要添加的世界坐标点。
## [param age] 该点的初始年龄（秒），正常采样为 0，插值补点按比例分配父点年龄。
func _append_point(point_pos: Vector2, age: float) -> void:
	_point_age.append(age)
	add_point(point_pos)
	_last_point_position = point_pos
