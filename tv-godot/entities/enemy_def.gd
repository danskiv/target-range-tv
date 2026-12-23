class_name EnemyDef
extends Resource
## Data-driven enemy definition resource for PULSE STRIKE v3.0.

@export var enemy_id: String = "scout_drone"
@export var display_name: String = "Scout Drone"
@export var base_hp: int = 40
@export var score_value: int = 100
@export var weakpoint_mult: float = 1.5
@export var move_speed: float = 3.5
@export var body_radius_m: float = 0.75
@export var weakpoint_radius_m: float = 0.35
@export var hit_radius_px: float = 28.0
@export var weakpoint_radius_px: float = 14.0
@export var has_front_shield: bool = false
@export var lock_on_duration_s: float = 0.0
@export var lock_on_interrupt_dmg: int = 30
@export var team_shield_damage: int = 0
@export var interrupt_bonus_score: int = 0
@export var overdrive_reward: float = 8.0
@export var is_boss: bool = false
@export var is_ally_decoy: bool = false
@export var aoe_radius_m: float = 0.0
@export var aoe_damage: int = 0
@export var aoe_stun_s: float = 0.0
