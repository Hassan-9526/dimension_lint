import 'package:dimension_lint/src/install.dart';
import 'package:dimension_lint/src/rule_registry.dart';
import 'package:yaml/yaml.dart';

/// The package's version.
///
/// A constant rather than a runtime read of `pubspec.yaml`: once the
/// executable is compiled by `dart pub global activate`, the pubspec is not
/// reliably reachable from the snapshot. A test pins this to the pubspec so
/// the two cannot drift.
const String packageVersion = '0.3.0';

/// The commands [parseArguments] recognizes.
enum CommandKind {
  /// Write the `plugins:` block into a project's `analysis_options.yaml`.
  init,

  /// Run `dart analyze` with the plugin's diagnostics in place.
  check,

  /// Describe the rules this package registers.
  rules,

  /// Print [packageVersion].
  version,

  /// Print usage.
  help,

  /// The arguments could not be understood; see [ParsedArguments.error].
  invalid,
}

/// A parsed command line.
class ParsedArguments {
  /// Which command to run.
  final CommandKind kind;

  /// The project directory, for [CommandKind.init] and [CommandKind.check].
  final String directory;

  /// Arguments passed through to `dart analyze` by [CommandKind.check].
  final List<String> forwarded;

  /// Why parsing failed, when [kind] is [CommandKind.invalid].
  final String? error;

  /// Creates a parsed command line.
  const ParsedArguments(
    this.kind, {
    this.directory = '.',
    this.forwarded = const [],
    this.error,
  });
}

/// Interprets [arguments].
///
/// Flags for `check` are forwarded verbatim rather than parsed: the set of
/// analyzer options is the analyzer's to define, and re-declaring it here
/// would reject flags that `dart analyze` accepts the moment it gains one.
ParsedArguments parseArguments(List<String> arguments) {
  if (arguments.isEmpty) {
    return const ParsedArguments(CommandKind.help);
  }

  var first = arguments.first;
  if (first == '-h' || first == '--help') {
    return const ParsedArguments(CommandKind.help);
  }
  if (first == '--version') {
    return const ParsedArguments(CommandKind.version);
  }
  if (first.startsWith('-')) {
    return ParsedArguments(
      CommandKind.invalid,
      error: "Unknown option '$first'.",
    );
  }

  var rest = arguments.skip(1).toList();

  switch (first) {
    case 'init':
      return _parseDirectoryOnly(CommandKind.init, rest);
    case 'rules':
      if (rest.isNotEmpty) {
        return ParsedArguments(
          CommandKind.invalid,
          error: "`rules` takes no arguments, but got '${rest.first}'.",
        );
      }
      return const ParsedArguments(CommandKind.rules);
    case 'check':
      return _parseCheck(rest);
    default:
      return ParsedArguments(
        CommandKind.invalid,
        error: "Unknown command '$first'.",
      );
  }
}

ParsedArguments _parseDirectoryOnly(CommandKind kind, List<String> rest) {
  var directory = '.';
  for (var i = 0; i < rest.length; i++) {
    var argument = rest[i];
    if (argument == '-C' || argument == '--directory') {
      if (i + 1 >= rest.length) {
        return ParsedArguments(
          CommandKind.invalid,
          error: '$argument requires a directory.',
        );
      }
      directory = rest[i + 1];
      i++;
    } else {
      return ParsedArguments(
        CommandKind.invalid,
        error: "Unexpected argument '$argument'.",
      );
    }
  }
  return ParsedArguments(kind, directory: directory);
}

ParsedArguments _parseCheck(List<String> rest) {
  var directory = '.';
  var forwarded = <String>[];

  for (var i = 0; i < rest.length; i++) {
    var argument = rest[i];
    if (argument == '-C' || argument == '--directory') {
      if (i + 1 >= rest.length) {
        return ParsedArguments(
          CommandKind.invalid,
          error: '$argument requires a directory.',
        );
      }
      directory = rest[i + 1];
      i++;
    } else {
      forwarded.add(argument);
    }
  }

  return ParsedArguments(
    CommandKind.check,
    directory: directory,
    forwarded: forwarded,
  );
}

/// The arguments `check` hands to `dart analyze`.
///
/// The directory comes last because `dart analyze` takes it positionally.
List<String> analyzeArguments(ParsedArguments parsed) => [
  'analyze',
  ...parsed.forwarded,
  parsed.directory,
];

/// Whether a project has opted into this plugin.
enum PluginConfiguration {
  /// `dimension_lint` is listed under a top-level `plugins:` key.
  enabled,

  /// The plugin is listed without any active dimension rules.
  noRulesEnabled,

  /// There is no `plugins:` entry for this package.
  absent,

  /// The file pulls in another options file with `include:`, which may enable
  /// the plugin somewhere this check cannot see.
  indeterminate,
}

/// Reports whether [contents] enables this plugin.
///
/// [contents] is the project's `analysis_options.yaml`, or `null` when there
/// is no such file.
PluginConfiguration inspectConfiguration(String? contents) {
  if (contents == null) return PluginConfiguration.absent;

  Object? parsed;
  try {
    parsed = loadYaml(contents);
  } on YamlException {
    return PluginConfiguration.indeterminate;
  }

  if (parsed is! YamlMap) return PluginConfiguration.absent;

  var plugins = parsed['plugins'];
  if (plugins is YamlMap && plugins.containsKey('dimension_lint')) {
    return hasEnabledRule(plugins['dimension_lint'])
        ? PluginConfiguration.enabled
        : PluginConfiguration.noRulesEnabled;
  }

  // An `include:` can enable the plugin in a file this check would have to
  // resolve -- possibly through a `package:` URI -- so report uncertainty
  // rather than claiming the plugin is missing.
  if (parsed.containsKey('include')) return PluginConfiguration.indeterminate;

  return PluginConfiguration.absent;
}

/// The message shown when a project has not enabled the plugin.
///
/// `dart analyze` would otherwise succeed while reporting none of this
/// package's diagnostics, which looks like a clean run rather than a missing
/// configuration.
String configurationHelp(String directory) =>
    'dimension_lint is not enabled in $directory/analysis_options.yaml, so\n'
    '`dart analyze` would report none of its diagnostics and still exit 0.\n'
    '\n'
    'Enable it with:\n'
    '\n'
    '    dimension_lint init\n'
    '\n'
    'or add this to analysis_options.yaml:\n'
    '\n'
    '$pluginBlock'
    '\n'
    'To analyze anyway, run `dart analyze` directly.';

/// Runs a subprocess and completes with its exit code.
///
/// Injected so that [runCheck] can be tested without starting an analyzer.
typedef ProcessRunner =
    Future<int> Function(String executable, List<String> arguments);

/// Runs `dart analyze` for [parsed], after checking the project opted in.
///
/// [optionsContents] is the project's `analysis_options.yaml`, or `null` when
/// it has none. Messages for the user go to [onMessage]. Returns the exit code
/// the command should exit with: the analyzer's own, unchanged, whenever the
/// analyzer ran at all.
Future<int> runCheck({
  required ParsedArguments parsed,
  required String? optionsContents,
  required void Function(String message) onMessage,
  required ProcessRunner runProcess,
  required String executable,
}) async {
  switch (inspectConfiguration(optionsContents)) {
    case PluginConfiguration.absent:
      onMessage(configurationHelp(parsed.directory));
      return 78; // EX_CONFIG
    case PluginConfiguration.noRulesEnabled:
      onMessage(
        'No dimension_lint rules are enabled in '
        '${parsed.directory}/analysis_options.yaml. $noRulesHelp',
      );
      return 78;
    case PluginConfiguration.indeterminate:
      // An `include:` may enable the plugin in a file this cannot resolve, so
      // warn and analyze rather than refusing a configuration that is
      // probably fine.
      onMessage(
        'Warning: could not confirm dimension_lint is enabled in '
        '${parsed.directory}/analysis_options.yaml.\n'
        'Check the YAML and any included options files.\n',
      );
    case PluginConfiguration.enabled:
      break;
  }

  return runProcess(executable, analyzeArguments(parsed));
}

/// A one-line-per-rule description of what this package registers.
String renderRules() {
  var buffer = StringBuffer(
    'dimension_lint $packageVersion registers these rules.\n'
    'All are lint rules, so each is off until enabled under `diagnostics`:\n\n',
  );
  for (var rule in createRules()) {
    buffer.writeln(rule.name);
    buffer.writeln('    ${rule.description}');
    buffer.writeln();
  }
  buffer.write(
    'Enable them with `dimension_lint init`, or set any to `error` in\n'
    'analysis_options.yaml to make it build-breaking.',
  );
  return buffer.toString();
}

/// Usage text.
const String usage = '''
dimension_lint -- raw dimension lints for Flutter.

Usage: dimension_lint <command> [options]

Commands:
  init     Enable the plugin in a project's analysis_options.yaml.
  check    Run `dart analyze` with this plugin's diagnostics in place.
  rules    Describe the rules this package registers.

Options:
  -C, --directory <dir>   The project to act on. Defaults to the current
                          directory. For `check`, becomes the directory
                          `dart analyze` is given.
      --version           Print the version of dimension_lint.
  -h, --help              Print this usage information.

Any other option given to `check` is forwarded to `dart analyze` unchanged,
including --fatal-infos and --fatal-warnings. Plugin lints report at info
severity, so --fatal-infos is what makes them fail a build.

The plugin is enabled in analysis_options.yaml rather than pubspec.yaml, so it
is never a dependency of the app it analyzes.''';
