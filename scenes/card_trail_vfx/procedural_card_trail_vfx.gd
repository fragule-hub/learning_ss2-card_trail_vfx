extends Node2D
class_name ProceduralCardTrailVfx

## 拖尾特效容器：跟随路径驱动节点的位置和朝向，管理内部的卡牌光晕、Line2D 拖尾和粒子效果。
## 生命周期：入场淡入（从零缩放弹出膨胀出现）→ 持续跟随 → 淡出消散 → 销毁。

# ───────────── 入场动画参数 ─────────────

## 入场弹出目标缩放。
## 两段式弹出的第一阶段终点，从零缩放到此值（0.4 倍），快速弹出产生"能量聚集释放"的视觉冲击。
const INTRO_POP_SCALE := Vector2.ONE * 0.4
## 弹出阶段时长（秒）。
## 第一阶段从 Vector2.ZERO 弹到 INTRO_POP_SCALE 所需时间，越短弹出越干脆。
const INTRO_POP_DURATION := 0.1
## 膨胀阶段时长（秒）。
## 第二阶段从 INTRO_POP_SCALE 膨胀到 Vector2.ONE（正常大小）所需时间，
## 与 glow/body 的 alpha 渐入并行播放，模拟光晕展开。
const INTRO_TWEEN_DURATION := 0.5
## 淡出消散时长（秒），与 Trail 的 fade_duration 保持视觉节奏一致。
## CardSoul 的透明度在此时间内从当前值渐隐到 0，同时 scale 膨胀到 FADE_OUT_SCALE。
const FADE_OUT_DURATION := 0.8
## 淡出时卡牌光晕的最终缩放。
## 透明度归零的同时略微放大（1.24 倍），模拟光晕"扩散消失"的视觉效果，避免单调地缩小消失。
const FADE_OUT_SCALE := Vector2.ONE * 1.24
## 淡出后等待已发射粒子自然消亡的时长（秒）。
## 必须略大于粒子系统（BigSparks）的 lifetime（1.2s），确保所有在途粒子演完再销毁节点，
## 避免粒子突然消失导致的视觉闪烁。
const PARTICLE_DYING_WAIT := 1.5

# ───────────── 透明度目标值 ─────────────

## Trail 光晕层（Glow）的目标透明度。
## 入场阶段 glow.alpha 从 0 渐入到此值（0.75），与 Body 层配合形成内外明暗对比。
const TRAIL_GLOW_ALPHA := 0.75
## Trail 卡牌本体层（Body）的目标透明度。
## 入场阶段 body.alpha 从 0 渐入到此值（0.5），比光晕层更暗，形成内外层明暗对比。
const TRAIL_BODY_ALPHA := 0.5

# ───────────── 场景节点引用 ─────────────

## 卡牌光晕根节点，承载入场弹出/膨胀动画和淡出动画。
@onready var _card_soul: Node2D = get_node("CardSoul")
## 光晕外层（ColorRect），通过 modulate:a 控制发光强度。
@onready var _glow: ColorRect = get_node("CardSoul/Glow")
## 卡牌本体面板（Panel），通过 modulate:a 控制实体感强弱。
@onready var _body: Panel = get_node("CardSoul/Body")
## 拖尾容器，其子节点为各层 Line2D 拖尾（ShadowTrail / OuterTrail / InnerTrail）。
@onready var _trails: Node2D = get_node("Trails")
## 粒子容器，其子节点为各 CPUParticles2D 发射器（火花等）。
@onready var _particles: Node2D = get_node("Particles")

# ───────────── 运行时状态 ─────────────

## 被跟随的目标节点（ProceduralCardFlyVfx），每帧同步其位置和朝向。
var _node_to_follow: Node2D
## 当前正在执行的 Tween，用于在新动画启动时 kill 旧动画避免冲突。
var _tween: Tween
## 等待粒子消亡的计时器，淡出完成后用 Timer 等待 PARTICLE_DYING_WAIT 再销毁自身。
var _fade_timer: Timer


## 外部调用入口：指定要跟随的目标节点（由 ProceduralCardFlyVfx 在创建时调用）。
func setup(node_to_follow: Node2D) -> void:
	_node_to_follow = node_to_follow


## 初始化：同步初始变换、启动入场弹出动画。
## CardSoul 的初始状态（scale/alpha）由 _start_intro_tween() 显式设置，不依赖场景默认值。
func _ready() -> void:
	if _node_to_follow == null:
		push_error("[ProceduralCardTrailVfx] No node to follow. Removing VFX instance.")
		queue_free()
		return

	# 入场初始状态由 _start_intro_tween() 显式设置。
	_sync_follow_transform()
	_start_intro_tween()


## 每帧处理：跟随目标节点的位置和朝向。
## 当目标节点失效时自动销毁自身，确保不会残留无主拖尾。
func _process(_delta: float) -> void:
	if not is_instance_valid(_node_to_follow):
		queue_free()
		return

	_sync_follow_transform()


## 淡出流程：通知 Trail 停止采样 → CardSoul 透明度归零 + 膨胀
## → 粒子停止发射 → 等待粒子消亡 → 销毁。
## Trail 自身通过 _age_points 机制让已有点自然老化消散，不依赖 modulate 控制。
func fade_out() -> void:
	set_process(false)
	# 通知所有 Trail 停止添加新点，已有点自然老化消散。
	for child in _trails.get_children():
		if child.has_method("start_fade"):
			child.start_fade()
	_replace_tween()
	_tween.tween_property(_card_soul, "modulate:a", 0.0, FADE_OUT_DURATION)\
		.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	_tween.parallel().tween_property(_card_soul, "scale", FADE_OUT_SCALE, FADE_OUT_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_stop_particles()
	await _tween.finished
	# 等待已发射粒子自然消亡后再销毁，避免视觉闪烁。
	_fade_timer = Timer.new()
	_fade_timer.one_shot = true
	add_child(_fade_timer)
	_fade_timer.start(PARTICLE_DYING_WAIT)
	await _fade_timer.timeout
	queue_free()


## 入场补间（两段连续放大）：
## 第一阶段：从零缩放快速弹到 INTRO_POP_SCALE（0.1s），产生弹出冲击感。
## 第二阶段：从 INTRO_POP_SCALE 膨胀到正常大小（0.5s），与 glow/body 的 alpha 动画并行。
## 使用 .set_delay() 显式延迟第二阶段启动，避免 .parallel() 链式调用的歧义。
func _start_intro_tween() -> void:
	_replace_tween()
	# 显式设置入场初始状态，不依赖场景默认值。
	_card_soul.scale = Vector2.ZERO
	_glow.modulate.a = 0.0
	_body.modulate.a = 0.0
	# 第一阶段：快速弹出。
	_tween.tween_property(_card_soul, "scale", INTRO_POP_SCALE, INTRO_POP_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	# 第二阶段：膨胀 + alpha（全部延迟第一阶段时长后并行启动）。
	_tween.tween_property(_card_soul, "scale", Vector2.ONE, INTRO_TWEEN_DURATION)\
		.set_delay(INTRO_POP_DURATION).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_tween.parallel().tween_property(_glow, "modulate:a", TRAIL_GLOW_ALPHA, INTRO_TWEEN_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_tween.parallel().tween_property(_body, "modulate:a", TRAIL_BODY_ALPHA, INTRO_TWEEN_DURATION)\
		.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


## 同步跟随变换：每帧将自身位置和朝向对齐到被跟随节点，实现拖尾头部始终贴合路径驱动节点。
func _sync_follow_transform() -> void:
	global_position = _node_to_follow.global_position
	rotation = _node_to_follow.rotation


## 停止所有粒子发射器，已有粒子按自身 lifetime 自然消亡，避免突然消失。
func _stop_particles() -> void:
	for child in _particles.get_children():
		if child is CPUParticles2D:
			child.emitting = false


## 替换当前 Tween：先 kill 旧 Tween（如果存在），再创建新 Tween。
## 确保任何时候只有一个活跃 Tween 在控制 CardSoul，避免动画冲突。
func _replace_tween() -> void:
	if _tween != null:
		_tween.kill()

	_tween = create_tween()


## 场景树退出清理：销毁活跃 Tween 和计时器，防止节点销毁后仍有回调触发。
func _exit_tree() -> void:
	if _tween != null:
		_tween.kill()
	if _fade_timer != null:
		_fade_timer.stop()
