# dimension_lint

Flag hardcoded box sizes, padding, and font sizes in Flutter code reviews
and in your editor. Use your existing design tokens or ScreenUtil extensions.

```dart
SizedBox(height: 16)             // flagged by raw_box_dimension
SizedBox(height: AppSpacing.md)  // accepted
```

## Quick start

From your Flutter project root, using Dart 3.11+ (Flutter 3.41+), run

```sh
dart pub global activate dimension_lint
dimension_lint init
```

Restart the Dart Analysis Server in your editor. To check the project in CI,
run

```sh
dimension_lint check --fatal-infos
```

Fresh CI runners need the global activation step as well. Commit the generated
`analysis_options.yaml` so the editor and CI use the same rules.

## Setup details

The installer runs on whichever `dart` is first on your `PATH`, so that one has
to be 3.11 or newer too -- an older Dart there fails with "version solving
failed" even when the project itself uses a newer SDK.

If the shell reports `dimension_lint: command not found`, the pub cache's `bin`
directory is not on your `PATH`. Either add it (`~/.pub-cache/bin`, or
`%LOCALAPPDATA%\Pub\Cache\bin` on Windows) or run the command the long way:

```sh
dart pub global run dimension_lint init
```

It writes the block below into the project's `analysis_options.yaml`, leaving
any existing content and comments untouched. Re-running it is a no-op, and if
the project already has a `plugins:` key for something else it prints what to
add rather than rewriting a block you own.

Or add it by hand, under the **top-level** `plugins:` key of
`analysis_options.yaml`:

```yaml
plugins:
  dimension_lint:
    version: ^0.3.0
    diagnostics:
      raw_box_dimension: true
      raw_edge_insets: true
      raw_font_size: true
```

Either way, run `dart pub get` and restart the Dart Analysis Server afterwards
(VS Code: **Dart: Restart Analysis Server**). The first analysis after that is
slow, because the server compiles the plugin before it can run.

Note that the plugin is **not** a `pubspec.yaml` dependency. `dart pub add`
only writes to `pubspec.yaml` and cannot enable a plugin, and the app being
analyzed never links against this package.

## Commands

The package ships a small CLI. It wraps the analyzer rather than replacing it:
`check` runs `dart analyze`, so the diagnostics are the same ones your editor
shows, produced by the same plugin.

| Command | Does |
| --- | --- |
| `dimension_lint init` | Enable the plugin in `analysis_options.yaml` |
| `dimension_lint check` | Run `dart analyze` with the plugin's diagnostics |
| `dimension_lint rules` | Describe the registered rules |
| `dimension_lint --version` | Print the package version |

Use `-C <dir>` with `init` or `check` to select another project.

Globally activated, the commands are spelled as above. If you prefer to add
the package as a `dev_dependency` instead, the same commands work through
`dart run`:

```sh
dart run dimension_lint check --fatal-infos
```

### `check`

```sh
dimension_lint check --fatal-infos
```

Everything other than `-C` is forwarded to `dart analyze` untouched, so
`--fatal-infos`, `--fatal-warnings` and anything the analyzer gains later all
work. The analyzer's own exit code is passed straight back, which is what lets
it gate a build.

It runs the `dart` that is running the command, rather than searching `PATH`,
so it cannot pick up a different SDK than the one you invoked.

One thing it adds over calling `dart analyze` yourself: if the project has not
enabled the plugin, `dart analyze` reports none of these diagnostics and still
exits `0`, which is indistinguishable from a clean run. `check` detects that
and exits `78` with instructions. Both `init` and `check` also exit `78` if a
local plugin entry enables zero registered rules. Edit its `diagnostics`
mapping to enable the rules you want. When the plugin is configured only
through an `include:`, `check` warns and runs the analyzer.

## Rules

### `raw_box_dimension`

Flags numeric literals passed as `width` or `height` to Flutter's `SizedBox`
and `Container`:

```
info - lib\home_view.dart:17:47 - Raw numeric literal used for 'width' on
'SizedBox'. Use the sizing convention this project has configured instead of a
raw value. - raw_box_dimension
```

What it does **not** flag, by design:

| Code | Why |
| --- | --- |
| `TextStyle(height: 1.2)` | A line-height multiplier, not a pixel value |
| `BorderSide(width: 1.6)` | A hairline, which must not scale |
| `Divider(thickness: 1)` | A hairline |
| `SizedBox(height: 16.h)` | Already follows a sizing convention |
| `SizedBox(height: AppSpacing.md)` | A design token |
| `SizedBox(height: spacing)` | Not a literal; out of scope |
| `SizedBox(height: 8 * 2)` | Not a literal; out of scope |

The rule whitelists **constructor types**, never parameter names. `height` on
`SizedBox` is a pixel measurement while `height` on `TextStyle` is a multiplier,
and only resolved type information distinguishes them — which is why this is an
analyzer plugin and not a regular expression.

### `raw_edge_insets`

Flags numeric literals passed to `EdgeInsets.all`, `EdgeInsets.symmetric`,
`EdgeInsets.only` and `EdgeInsets.fromLTRB`. `fromLTRB` reports one diagnostic
per raw dimension, naming each position:

```
info - lib\home_view.dart:44:56 - Raw numeric literal used for 'left' on
'EdgeInsets.fromLTRB'. - raw_edge_insets
info - lib\home_view.dart:44:59 - Raw numeric literal used for 'top' on
'EdgeInsets.fromLTRB'. - raw_edge_insets
```

### `raw_font_size`

Flags numeric literals passed as `TextStyle.fontSize`. `TextStyle.height` is a
line-height multiplier and is never reported, so the two parameters on the same
type behave differently — which is only possible with resolved type
information.

### Dot shorthands

Since Dart 3.10 a constructor can be written as a shorthand, letting the context
type supply the class. Both forms are reported identically:

```dart
padding: const EdgeInsets.all(16),  // reported
padding: .all(16),                  // reported
```

This needs more than matching the shorthand's name. `Padding.padding` is typed
`EdgeInsetsGeometry`, so `.all(16)` resolves to the redirecting factory
`EdgeInsetsGeometry.all` that Flutter declares for exactly this purpose, not to
`EdgeInsets.all`. The rules follow the redirect to the constructor actually
invoked.

## Not covered yet

Only the types listed above are inspected. These are recognized sizing APIs
that no rule currently matches, so a raw literal in one is **not** reported:

| Not reported | |
| --- | --- |
| `Positioned(top: 12)` | and `left`, `right`, `bottom` |
| `SizedBox.square(dimension: 48)` | and `SizedBox.fromSize` |
| `EdgeInsetsDirectional.only(start: 16)` | and `EdgeInsetsDirectional.fromSTEB` |
| `BorderRadius.circular(12)` | and the other radius constructors |
| `Icon(size: 32)` | |
| `Container(constraints: ...)` | `BoxConstraints` dimensions |

These are gaps rather than deliberate exclusions — unlike the cases in the
tables above, which are wrong to report. Open an issue if one of them is
blocking you.

## Configuration

There is deliberately very little. `analysis_server_plugin` cannot pass
arguments to a rule — a rule's entry in `analysis_options.yaml` can only set
whether it is enabled and at what severity — so this package does not pretend
to offer tunable options that would have nowhere to live.

What you get instead:

**Severity.** Promote a rule to a build-breaking error:

```yaml
plugins:
  dimension_lint:
    version: ^0.3.0
    diagnostics:
      raw_box_dimension: error
```

**`0` and `1` are never reported.** They are structural rather than design
values: `EdgeInsets.only(left: 0)` carries no scaling intent, and a hairline of
`1` must not scale.

**Excluding files** uses the analyzer's own mechanism, which applies to plugin
diagnostics too. Theme files that define your tokens should be excluded — the
raw numbers there are the single source of truth and are correct:

```yaml
analyzer:
  exclude:
    - lib/core/theme/**
```

**Suppressing one case** uses a namespaced ignore comment:

```dart
// ignore: dimension_lint/raw_box_dimension
const SizedBox(width: 42);

// ignore_for_file: dimension_lint/raw_font_size
```

### No `mode` setting

The rules inspect **numeric literals only**, which makes a
`screenutil`-versus-`tokens` mode unnecessary: `16.h` is a property access and
`AppSpacing.md` a static field reference, so both are structurally "not a
literal" and pass under either convention. A mode setting would change nothing.

## Running in CI

Use `dimension_lint check`, or `dart analyze` -- but **not**
`flutter analyze`:

```sh
dimension_lint check --fatal-infos
```

```sh
dart analyze --fatal-infos
```

The two run the same analysis. `check` additionally fails loudly when the
plugin is not configured, instead of exiting `0` having reported nothing.

Two reasons:

1. On every stable Flutter this package supports, `flutter analyze` drops
   analyzer plugin diagnostics and reports "No issues found!" even when
   violations exist ([flutter/flutter#187999][], root cause
   [dart-lang/sdk#63787][]). A fix is reported to have landed on the 3.50 beta,
   so this will stop being true on newer stable releases -- but the floor here
   is Flutter 3.41, and `dart analyze` is correct on every version either way.
2. Plugin lints report at `info` severity, so `dart analyze` exits `0` without
   `--fatal-infos` and CI would pass silently. This reason does not expire.

[flutter/flutter#187999]: https://github.com/flutter/flutter/issues/187999
[dart-lang/sdk#63787]: https://github.com/dart-lang/sdk/issues/63787

## Quick fixes

None, deliberately. `.w` vs `.h` vs `.r` is a semantic choice rather than a
mechanical one — many teams use `.w` on both axes to avoid tablet distortion, so
auto-appending `.h` can be actively wrong. `16.h` is also not a constant
expression, so "fixing" it inside `const SizedBox(...)` would break
compilation.

## License

MIT

Created by [Hassan Amir](https://hassanamir.online).
