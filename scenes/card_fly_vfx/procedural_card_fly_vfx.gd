extends Node2D
class_name ProceduralCardFlyVfx

## 卡牌飞行特效：沿二次贝塞尔曲线移动，生成并管理拖尾特效。
## 自身无视觉表现，仅作为路径驱动器和拖尾生命周期管理器。
## 生命周期：飞行阶段（沿曲线加速移动）→ 收尾阶段（淡出拖尾）→ 销毁。

## 拖尾特效场景资源，飞行开始时实例化一次，由本节点管理其生命周期。
const PROCEDURAL_CARD_TRAIL_VFX = preload("res://scenes/card_trail_vfx/procedural_card_trail_vfx.tscn")
## 前瞻偏移量（进度值，0~1 范围）。
## 用于计算曲线上的"前瞻点"：在当前进度基础上超前 0.05，以此确定卡牌朝向。
## 效果等同于 look-ahead 平滑技术，避免在贝塞尔曲线转弯处出现旋转突变。
## 值越大前瞻越远，旋转越提前但可能在起点处过度；值越小跟随越紧但易抖动。
const LOOK_AHEAD_OFFSET := 0.05
## 旋转角度偏移（弧度）。
## 由于卡牌精灵的"上方向"默认朝上（-Y），而向量 .angle() 以右方向（+X）为 0，
## 需要加 90°（PI/2）让卡牌朝向与运动方向对齐。
const ROTATION_OFFSET := PI / 2.0
## 旋转插值平滑系数（每秒插值速率）。
## 值越大旋转跟得越快（更"硬"），值越小旋转越延迟（更"飘"）。
## 实际使用 lerp_angle(current, target, delta * ROTATION_SMOOTHING) 实现帧率无关的平滑。
const ROTATION_SMOOTHING := 12.0
## 拖尾触发淡出的飞行进度阈值。
## 当飞行进度超过 (1 - TRAIL_FADE_PROGRESS) 即 76% 时，提前触发拖尾淡出，
## 使拖尾在卡牌到达终点前就开始消散，避免到达终点后拖尾突兀截断。
const TRAIL_FADE_PROGRESS := 0.24

## 拖尾特效节点实例，由 _create_trail() 创建，作为兄弟节点挂入场景树。
var _trail_vfx: ProceduralCardTrailVfx
## 贝塞尔曲线起点（世界坐标）。
var _start_pos := Vector2.ZERO
## 贝塞尔曲线终点（世界坐标）。
var _end_pos := Vector2.ZERO
## 贝塞尔曲线控制点（世界坐标），由起终点中点向上偏移 _arc_height 得到。
var _control_point := Vector2.ZERO

## 飞行总时长（秒），随机化以增加自然感。
var _duration := 1.0
## 当前速度（单位/秒），每帧累加 _accel 实现加速运动。
var _speed := 1.1
## 加速度（单位/秒²），驱动 _speed 匀加速增长，让飞行末段更快。
var _accel := 2.0
## 弧线高度（像素），控制贝塞尔曲线的弯曲程度。
## 终点在屏幕上半区时弧线向上（负值），下半区时向下（正值+随机偏移）。
var _arc_height := 0.0
## 拖尾是否已进入淡出阶段，防止重复触发淡出。
var _trail_fading := false
## 是否已被取消（节点离开场景树时置 true），用于提前终止飞行循环。
var _cancelled := false


## 外部调用入口：设置起终点，节点加入场景树后自动开始动画。
func setup(start_pos: Vector2, end_pos: Vector2) -> void:
	_start_pos = start_pos
	_end_pos = end_pos


## 场景树就绪后：定位到起点、配置随机化运动参数、创建拖尾、延迟启动动画。
func _ready() -> void:
	global_position = _start_pos
	_configure_motion()
	_create_trail()
	call_deferred("_begin_animation")


## 延迟一帧启动动画，确保拖尾节点已就绪。
func _begin_animation() -> void:
	await _play_anim()


## 每次播放都轻微随机化运动参数，让同一起终点的多次飞行在视觉上各不相同。
## 随机范围：速度 1.05~1.2、加速度 1.9~2.35、时长 0.95~1.45s、弧高 120~280px。
func _configure_motion() -> void:
	var arc_offset := randf_range(120.0, 280.0)
	_speed = randf_range(1.05, 1.2)
	_accel = randf_range(1.9, 2.35)
	_duration = randf_range(0.95, 1.45)
	# 终点在屏幕上半区时弧线向上（-420），下半区时向下（420 + 随机偏移），视觉区分上下飞行。
	_arc_height = -420.0 if _end_pos.y < get_viewport_rect().size.y * 0.5 else 420.0 + arc_offset
	_control_point = _start_pos.lerp(_end_pos, 0.5)
	_control_point.y -= _arc_height


## 创建拖尾特效节点，作为本节点的兄弟节点（同父），确保拖尾与飞行节点在场景树中平级。
## 拖尾的 z_index 比飞行节点低 1，保证视觉上位于卡牌后方。
func _create_trail() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return

	_trail_vfx = PROCEDURAL_CARD_TRAIL_VFX.instantiate() as ProceduralCardTrailVfx
	if _trail_vfx == null:
		push_error("[ProceduralCardFlyVfx] Failed to instantiate trail scene.")
		return

	_trail_vfx.setup(self)
	_trail_vfx.z_index = z_index - 1
	parent_node.add_child(_trail_vfx)


## 播放流程：飞行阶段 → 收尾阶段（淡出拖尾）→ 销毁。
## 若飞行被取消（节点离开场景树），直接跳过收尾阶段。
func _play_anim() -> void:
	var interrupted := await _play_flight_phase()
	if not interrupted:
		global_position = _end_pos
		_wait_for_trail_fadeout()

	# 拖尾淡出完成后由 _on_trail_finished 调用 queue_free。
	if not interrupted and _trail_vfx == null:
		queue_free()


## 飞行阶段主循环：每帧根据 elapsed 时间推进贝塞尔曲线进度和朝向。
## 当 elapsed >= _duration 时飞行结束。
## 返回 true 表示被取消（节点已离开场景树）。
func _play_flight_phase() -> bool:
	var elapsed := 0.0
	while elapsed < _duration:
		await get_tree().process_frame
		if _cancelled:
			return true

		var delta_f := get_process_delta_time()
		elapsed = _advance_elapsed(elapsed, delta_f, true)

		var progress := _progress_from_elapsed(elapsed)
		var look_ahead_progress := _progress_from_elapsed(elapsed + LOOK_AHEAD_OFFSET)
		_update_flight_transform(progress, look_ahead_progress, delta_f)

	return false


## 收尾阶段：触发拖尾淡出动画，等待其完成后销毁自身。
## 拖尾通过 tree_exited 信号通知销毁，确保视觉上拖尾完全消失后飞行节点才被移除。
func _wait_for_trail_fadeout() -> void:
	if not is_instance_valid(_trail_vfx) or _trail_fading:
		queue_free()
		return

	_trail_fading = true
	# 拖尾淡出后会自行 queue_free，监听其 tree_exited 信号来销毁自身。
	_trail_vfx.tree_exited.connect(queue_free)
	_trail_vfx.fade_out()


## 推进已用时间：每帧累加当前速度 * delta，可选叠加加速度使运动越来越快。
## [param elapsed] 当前已用时间。
## [param delta_f] 帧间隔（秒）。
## [param apply_accel] 是否叠加加速度（飞行阶段为 true，可扩展其他阶段为 false）。
func _advance_elapsed(elapsed: float, delta_f: float, apply_accel: bool) -> float:
	elapsed += _speed * delta_f
	if apply_accel:
		_speed += _accel * delta_f
	return elapsed


## 将已用时间转换为曲线进度（0~1），用于贝塞尔插值。
## 除以 _duration 实现归一化，clampf 确保不越界。
func _progress_from_elapsed(elapsed: float) -> float:
	return clampf(elapsed / _duration, 0.0, 1.0)


## 更新飞行变换：位置由贝塞尔插值确定，朝向由前瞻点方向确定。
## 旋转使用 lerp_angle 实现帧率无关的平滑过渡，避免朝向突变。
## [param progress] 当前曲线进度（0~1）。
## [param look_ahead_progress] 前瞻曲线进度（当前进度 + LOOK_AHEAD_OFFSET）。
## [param delta_f] 帧间隔，用于旋转平滑插值。
func _update_flight_transform(progress: float, look_ahead_progress: float, delta_f: float) -> void:
	var look_ahead_position := _bezier(_start_pos, _end_pos, _control_point, look_ahead_progress)
	global_position = _bezier(_start_pos, _end_pos, _control_point, progress)
	rotation = lerp_angle(rotation, (look_ahead_position - global_position).angle() + ROTATION_OFFSET, delta_f * ROTATION_SMOOTHING)


## 节点离开场景树时的清理：标记取消状态，并销毁尚未淡出的拖尾。
func _exit_tree() -> void:
	_cancelled = true
	if is_instance_valid(_trail_vfx) and not _trail_fading:
		_trail_vfx.queue_free()


## 二次贝塞尔曲线插值：根据进度 t 在起点 v0、控制点 c0、终点 v1 之间插值。
## 公式：B(t) = (1-t)²·v0 + 2·(1-t)·t·c0 + t²·v1。
## t 被 clamp 到 [0, 1] 防止越界。
static func _bezier(v0: Vector2, v1: Vector2, c0: Vector2, t: float) -> Vector2:
	var ct := clampf(t, 0.0, 1.0)
	var inv := 1.0 - ct
	return inv * inv * v0 + 2.0 * inv * ct * c0 + ct * ct * v1
