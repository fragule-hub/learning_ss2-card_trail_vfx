extends Node2D
class_name Main

## 演示入口场景：监听鼠标点击，设置起终点后实例化并播放卡牌飞行特效。
## 左键：第一次点击设起点（绿色标记），第二次点击设终点（红色标记）并播放特效。
## 右键：以上一次的起终点重播特效。
## 生命周期：常驻运行，无销毁时机。

## 卡牌飞行特效场景资源，每次播放时实例化一个新节点。
const PROCEDURAL_CARD_FLY_VFX = preload("res://scenes/card_fly_vfx/procedural_card_fly_vfx.tscn")
## 标记矩形的尺寸（像素），用于将标记中心对齐到点击位置。
## 必须与场景中 StartMarker / EndMarker 节点的实际 size 保持一致。
const MARKER_SIZE := Vector2(20, 20)

## 交互状态机：
## - IDLE：等待第一次点击（设起点）。
## - WAITING_END：已设起点，等待第二次点击（设终点）并播放特效。
enum State { IDLE, WAITING_END }

## 记录当前轮次的起点坐标（像素，世界坐标系）。
var _start_position := Vector2.ZERO
## 记录当前轮次的终点坐标（像素，世界坐标系）。
var _end_position := Vector2.ZERO
## 当前交互状态，驱动左键点击的两步逻辑。
var _state := State.IDLE

## 预置在场景中的起点标记节点，通过切换 visible 控制显示/隐藏。
@onready var _start_marker: ColorRect = $StartMarker
## 预置在场景中的终点标记节点，通过切换 visible 控制显示/隐藏。
@onready var _end_marker: ColorRect = $EndMarker


## 输入处理：分发鼠标左键（设起终点）和右键（重播特效）事件。
func _input(event: InputEvent) -> void:
	if event.is_action_pressed("mouse_left"):
		_handle_left_click(get_global_mouse_position())
		return

	if event.is_action_pressed("mouse_right"):
		_play_effect()
		return


## 左键点击逻辑：IDLE 状态下设起点并切到 WAITING_END，
## WAITING_END 状态下设终点并立即播放特效，随后回到 IDLE。
func _handle_left_click(click_position: Vector2) -> void:
	if _state == State.IDLE:
		_hide_markers()
		_start_position = click_position
		_state = State.WAITING_END
		_show_marker(_start_marker, click_position)
		return

	_end_position = click_position
	_show_marker(_end_marker, click_position)
	_state = State.IDLE
	_play_effect()


## 实例化飞行特效节点，设置起终点后挂入场景树开始播放。
func _play_effect() -> void:
	var fly_vfx = PROCEDURAL_CARD_FLY_VFX.instantiate() as ProceduralCardFlyVfx
	if fly_vfx == null:
		return

	fly_vfx.setup(_start_position, _end_position)
	self.add_child(fly_vfx)


## 将预置标记移动到指定位置（居中对齐）并显示。
## [param marker] 要操作的标记节点。
## [param pos] 目标世界坐标，标记中心将对齐到此处。
func _show_marker(marker: ColorRect, pos: Vector2) -> void:
	marker.position = pos - MARKER_SIZE * 0.5
	marker.visible = true


## 隐藏所有标记（不清除节点，仅切换 visible，下次使用时重新定位）。
func _hide_markers() -> void:
	_start_marker.visible = false
	_end_marker.visible = false
