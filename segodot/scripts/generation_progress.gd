extends Control
## Blocking presentation for progress emitted by the original generation worker.
## Edit generation_progress.tscn to change its layout without changing bridge logic.

@onready var title_label: Label = %Title
@onready var detail_label: Label = %Detail


func present(progress: Dictionary) -> void:
	title_label.text = str(progress.get("title", "Generating planet…"))
	detail_label.text = str(progress.get("detail", ""))
	show()
