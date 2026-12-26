# Spectrum handoff

Updated 2026-10-05, after the one-app overhaul. Resume here, then read
[workflow preferences](workflow.md), [direction](../DIRECTION.md), and the
repository's [agent guide](../../AGENTS.md). Apply the project-local `unslop`
skill to all writing. Keep replies concise.

## Where things stand

Spectrum is one app (`blood/app`) over an app-managed library.
Home lists projects; a project shows its images and canvases. Images open in the
image editor (Color with Light, Color, Curves, Mixer, Grading, and Detail
sections; Crop; Info; Compare; Export). Canvases open in the canvas editor
(Overview, Layers, Style, Canvas, and tool modes; the sidebar mode list opens
with ⌘ held for 500 ms). Eight preview reviews shaped the canvas editor; Git
holds their record.
The user said the canvas is close to done.

The overhaul made each asset one document in the library, removed the egui apps,
old formats, and the live bridge, and moved the CLI to assets only. Next work is
in [overhaul follow-ups](../../tasks/overhaul-follow-ups.md); the user also wants
a history tree view ([revision lifecycle](../../tasks/revision-lifecycle.md)).

## Builds and releases

Work ships as pull requests. Each one gets a Spectrum Dev build
(`dev-pr-<number>`) that the user installs from Spectrum Dev's Settings; say
when it is ready. Nightlies and stable releases are cut only when the user
asks. The [agent guide](../../AGENTS.md) and [Development](../DEVELOPMENT.md),
"Releases", describe both.

## Decisions to preserve

The app draws natively. The user approved the look of GPUI Component's controls,
which Spectrum's own follow to the pixel; Spectrum controls the theme. The style reference is the ChatGPT desktop app: minimal gray, spacious,
softly rounded, restrained; no colorful branding. The reference image is at
`/home/shawn/.t3/userdata/attachments/fa0938c1-00c7-4d33-87c2-958909e04540-717dd324-e038-4a31-a89c-de8407a0a933.png`.

Keep a full-height content area and a switchable sidebar on either side holding
the current mode's controls. Photoshop muscle memory matters, values are
typeable, and layouts must not shift. An image is its own asset with color and
crop; layered work happens on a canvas. Placed images default to local editing;
global editing needs a deliberate entry ("Edit locally", "Edit globally").

## Verification and local setup

[Development](../DEVELOPMENT.md) has the setup and commands. Run the app against a
test library via `--library`; never the user's real library. To look at a screen
without a person at the computer, write a script of clicks and typing and run it
with `--script` ([blood/screens](../../blood/screens/README.md)). Stray app processes
skew benchmarks.

Finish work as a pull request, as the [agent guide](../../AGENTS.md) says.
Run the full validation loop after code, packaging, or CI changes, and the
strict benchmarks after rendering or interaction changes. Do not ask the user
to perform checks that can be done on a build machine.
