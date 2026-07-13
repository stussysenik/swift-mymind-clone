# Spec Delta: theming

## ADDED Requirements

### Requirement: User-authored themes
The app SHALL let the user author the theme, not merely pick from a fixed set. A
theme SHALL be a value the user can create, edit, name, duplicate, and delete, and it
SHALL persist across launches. Shipped presets are starting points the user can fork —
never a ceiling.

A theme SHALL be an immutable value type (`UI = f(state)`), resolved once at the root
and read through the SwiftUI environment, so no view holds its own copy of a color.

#### Scenario: Author a theme from scratch
- **WHEN** the user creates a theme and edits its colors
- **THEN** every surface (feed, detail, capture, search, graph) re-renders in those
  colors immediately, with no relaunch and no view left on the old palette

#### Scenario: Themes persist
- **WHEN** the user force-quits and relaunches
- **THEN** the active theme and all user-authored themes are restored exactly

#### Scenario: Fork a preset
- **WHEN** the user duplicates a shipped preset and changes one color
- **THEN** a new user-owned theme is created and the preset itself is left unmodified

### Requirement: Direct color manipulation
Every user-facing color role in the theme SHALL be editable with a color picker
(`ColorPicker`), including opacity where the role supports it. The user SHALL be able
to enter an exact value (hex) as well as pick visually, so a theme can be reproduced
precisely rather than approximated by eye.

Color roles SHALL be **semantic** (background, surface, accent, primary text,
secondary text, and the per-card-type accents), never per-view one-offs — so a role
edited once takes effect everywhere it is used.

#### Scenario: Pick a color visually
- **WHEN** the user opens the color picker for the accent role and chooses a color
- **THEN** the accent updates live across the app as the picker moves — the user sees
  the result while choosing, not after committing

#### Scenario: Enter an exact color
- **WHEN** the user types a hex value into a color role
- **THEN** that exact color is applied, and an invalid value is rejected without
  corrupting the theme

### Requirement: Themes drive the craft layer
The visual-craft surfaces SHALL derive from the active theme rather than hardcoded
colors, so customization reaches the parts of the app that make it feel alive.
`MeshGradient` control colors and the `colorEffect`/`layerEffect` shader uniforms
SHALL be fed from theme roles.

#### Scenario: Custom theme reaches the shaders
- **WHEN** the user changes the accent color
- **THEN** the mesh-gradient enrichment shimmer and the hero shader surface render in
  the new accent — no surface stays on a stale or hardcoded palette

### Requirement: Customization never breaks legibility
A user-authored theme SHALL NOT be able to render the app unusable. The app SHALL
compute contrast for text-on-surface role pairs and SHALL warn the user in the editor
when a pairing falls below WCAG AA (4.5:1 for body text).

The app SHALL respect the system light/dark appearance and Dynamic Type regardless of
the active theme, and SHALL offer a one-tap reset to the default theme.

#### Scenario: Illegible pairing is surfaced
- **WHEN** the user picks a text color whose contrast against its surface is below 4.5:1
- **THEN** the editor warns, showing the measured ratio — the user may still proceed
  (it is their tool), but is never left unaware

#### Scenario: Escape hatch
- **WHEN** the user resets to the default theme
- **THEN** the app returns to its shipped palette in one action, without deleting the
  user's authored themes
