extends Control

const ROTATION_SPEED_RADIANS_PER_SECOND := 1.0

var tap_count := 0

@onready var logo: Sprite2D = $Logo
@onready var counter_label: Label = $CounterLabel
@onready var tap_button: Button = $TapButton


func _ready() -> void:
	tap_button.pressed.connect(_on_tap_button_pressed)


func _process(delta: float) -> void:
	logo.rotation += ROTATION_SPEED_RADIANS_PER_SECOND * delta


func _on_tap_button_pressed() -> void:
	tap_count += 1
	counter_label.text = "Taps: %d" % tap_count
