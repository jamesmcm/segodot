# macOS support investigation

SEGodot currently supports Linux x86-64. Apple Silicon is a viable target for a
future macOS preview, though SEGodot has not yet been tested on macOS.

## Shadow Empire on Mac today

The base game officially supports 64-bit Windows. The Steam, Matrix, and GOG
listings offer Windows builds. Valve Proton is the compatibility layer for
running the Windows build on Linux. [Steam system requirements](https://store.steampowered.com/app/1154840/Shadow_Empire/) · [Matrix Games](https://www.matrixgames.com/game/shadow-empire) · [GOG](https://www.gog.com/en/game/shadow_empire) · [Valve Proton](https://github.com/ValveSoftware/Proton)

A player reported running the Steam version on an M4 MacBook Pro with macOS
26.6.2 and CrossOver 26.3. The report used Windows Steam in a CrossOver bottle
and disabled both Direct2D options. The player observed blocky menu fonts.
Another player reported that installing Windows GDI+ and Core Fonts in the
bottle improved the fonts. This is community evidence for the original game on
Apple Silicon. [Matrix Games forum thread](https://forums.matrixgames.com/viewtopic.php?p=5289272)

## Proposed SEGodot approach

Run standard Godot as an arm64 macOS app and keep the existing local bridge to a
separate Mono host. The host loads the user's supported Windows game assembly
from a private staged copy. Godot already provides an Apple Silicon build.
Homebrew offers Apple Silicon packages for Mono and `libgdiplus`, and MonoMod
has merged macOS arm64 support. The first open question is whether the pinned
Harmony build can apply SEGodot's patches to the actual game under arm64 Mono.
[Godot 4.7.2 downloads](https://godotengine.org/download/archive/4.7.2-stable/) · [Homebrew Mono](https://formulae.brew.sh/formula/mono) · [Homebrew libgdiplus](https://formulae.brew.sh/formula/mono-libgdiplus) · [MonoMod arm64 support](https://github.com/MonoMod/MonoMod/pull/241)

| Area | Work to investigate |
| --- | --- |
| Game installation | Accept an explicit path to a user-owned Windows installation, such as one in a CrossOver bottle. Verify the supported Steam executable's SHA-256 and stage a private copy as on Linux. |
| Launcher | Replace GNU `cp --reflink=auto` in [launch.py](../tools/launch.py) with a portable staging path on macOS. Use a private temporary directory in place of `/dev/shm` when needed by the compatibility view. Locate the Godot app executable and use the native macOS window during testing. |
| Build and runtime | Make [build_host.sh](../tools/build_host.sh) and the [environment checker](../tools/check_environment.py) locate Mono's .NET Framework 4.8 reference assemblies without a Linux-specific path. Locate a working `Microsoft.VisualBasic.dll` implementation without assuming a Linux Proton directory. |
| Windows drawing and fonts | Prove that the windowless WinForms shims and `System.Drawing` work on arm64 Mono. Adapt [font registration](../host/HostFonts.cs) to the macOS fontconfig library and compare report layout, counters, and dialog text on a Retina display. |
| Steam DLC | Adapt [Steamworks discovery and loading](../host/HostSteam.cs) from Linux `.so` libraries to a compatible macOS Steamworks library. Check both architecture and Steam client connectivity, then test owned Oceania and Republica saves. |

If native Mono is blocked, a translated x86-64 Mono host or a Windows host
inside CrossOver could help diagnose the issue. The CrossOver route would
require its own launcher and validation of paths shared with Godot. Apple
currently documents general Rosetta availability through macOS 27, with
limited use from macOS 28, so a translated host is best treated as an
experiment. [Apple Rosetta support](https://support.apple.com/en-us/102527)

## What to prove on Apple Silicon

1. Record the macOS, Mono, Godot, and game versions. Build the host with the
   pinned Harmony dependency and verify that it loads the game assembly,
   installs its patches, and serves the welcome menu over the local bridge.
2. Launch arm64 Godot and use a disposable runtime and save directory. Start a
   new campaign, reach the first turn, save, reload from the welcome menu, and
   verify the save companion and the original input save.
3. Check Retina rendering, resizing, trackpad and mouse input, keyboard
   shortcuts, audio, dialogs, and process cleanup. Validate the Steam DLC path
   before advertising DLC support.
4. If distributing a macOS app bundle, test installation on a clean Mac and
   account for signing and notarization of the app and bundled components.
   [Godot macOS export guide](https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_macos.html)
