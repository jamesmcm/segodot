PYTHON ?= python3
GODOT ?= godot

.PHONY: bootstrap check setup install-desktop format lint test test-gpu release

bootstrap:
	$(PYTHON) tools/bootstrap.py

check:
	$(PYTHON) tools/check_environment.py

setup: bootstrap check

install-desktop:
	$(PYTHON) tools/install_desktop.py

format:
	ruff format tools tests
	gdformat segodot/scripts segodot/tests

lint:
	ruff format --check tools tests
	gdformat --check segodot/scripts segodot/tests
	gdlint segodot/scripts

test:
	$(GODOT) --headless --path segodot --editor --import --quit
	$(GODOT) --headless --path segodot --script res://tests/test_scripts.gd
	$(GODOT) --headless --path segodot --script res://tests/test_frontend.gd
	$(GODOT) --headless --path segodot --script res://tests/test_native_frontend.gd
	$(GODOT) --headless --path segodot --script res://tests/test_launcher_settings.gd
	$(GODOT) --headless --path segodot --script res://tests/test_planned_orders.gd
	$(GODOT) --headless --path segodot --script res://tests/test_management_guidance.gd
	$(GODOT) --headless --path segodot --script res://tests/test_usability_ui.gd
	$(PYTHON) -m unittest discover -s tests

test-gpu:
	xvfb-run -a $(GODOT) --path segodot --script res://tests/test_terrain_shader.gd
	xvfb-run -a $(GODOT) --path segodot --script res://tests/test_usability_ui.gd

release: lint test
	$(PYTHON) tools/release.py
