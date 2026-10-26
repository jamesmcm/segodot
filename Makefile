PYTHON ?= python3
GODOT ?= godot

.PHONY: bootstrap check format lint test test-gpu release

bootstrap:
	$(PYTHON) tools/bootstrap.py

check:
	$(PYTHON) tools/check_environment.py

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
	$(PYTHON) -m unittest discover -s tests

test-gpu:
	xvfb-run -a $(GODOT) --path segodot --script res://tests/test_terrain_shader.gd

release: lint test
	$(PYTHON) tools/release.py
