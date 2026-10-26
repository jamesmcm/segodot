# Contributing

Read the [development guide](docs/DEVELOPMENT.md) for setup and validation, and the
[Godot project guide](docs/GODOT.md) for the scene tree, module boundaries and extension points.

Use the standard Godot editor and GDScript for frontend work. Keep gameplay rules,
visibility decisions and order validation in the original engine; present its
filtered snapshots and semantic controls in Godot. Use scenes and containers for
fixed UI, and code for controls whose geometry comes from engine documents.

Install the pinned development tools and run `make format`, `make lint`, and
`make test`. Run `make test-gpu` when changing terrain, sprites or shaders. Changes
to bridge commands, dialogs or screen transitions also need a live test on a
disposable runtime; see the development guide.

Include the behavior changed and the checks run when submitting a change. Update
the protocol documentation when changing wire fields. Avoid adding installed game
files, saves, credentials, generated caches or dependency binaries. Original
contributions use the project's [MIT license](LICENSE).
