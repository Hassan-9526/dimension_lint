import 'package:dimension_lint/src/rule_registry.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// The constraint written into a project's `analysis_options.yaml`.
///
/// Kept in step with the package's own version by a test, so that a release
/// cannot ship an installer that configures an older plugin than itself.
const String pluginVersionConstraint = '^0.3.0';

/// The block [configurePlugins] appends when a project has no `plugins:` key.
const String pluginBlock =
    '''
plugins:
  dimension_lint:
    version: $pluginVersionConstraint
    diagnostics:
      raw_box_dimension: true
      raw_edge_insets: true
      raw_font_size: true
''';

/// What [configurePlugins] did, or why it declined to do anything.
enum InstallOutcome {
  /// The `plugins:` block was appended.
  configured,

  /// `dimension_lint` was already listed under `plugins:`; nothing changed.
  alreadyConfigured,

  /// The plugin exists but none of its diagnostics is enabled.
  noRulesEnabled,

  /// A `plugins:` key exists for other plugins. Merging into it would have to
  /// rewrite a structure the project owns, so the caller is told to edit by
  /// hand instead.
  otherPluginsPresent,

  /// The options file cannot safely be edited as a YAML mapping.
  malformed,
}

/// The result of inspecting a project's `analysis_options.yaml`.
class InstallResult {
  /// What happened.
  final InstallOutcome outcome;

  /// The file's new contents, or `null` when nothing should be written.
  final String? contents;

  /// Creates a result.
  const InstallResult(this.outcome, [this.contents]);
}

/// Adds the `dimension_lint` plugin block to [contents].
///
/// Edits only the plugin configuration and validates the result before
/// returning any text for the caller to write.
InstallResult configurePlugins(String contents) {
  try {
    var parsed = loadYaml(contents);
    String updated;
    if (parsed == null) {
      var newline = contents.contains('\r\n') ? '\r\n' : '\n';
      var separator = contents.isEmpty || contents.endsWith('\n')
          ? ''
          : newline;
      updated = contents + separator + pluginBlock.replaceAll('\n', newline);
    } else if (parsed is YamlMap) {
      var plugins = parsed['plugins'];
      if (plugins is YamlMap && plugins.containsKey('dimension_lint')) {
        return InstallResult(
          hasEnabledRule(plugins['dimension_lint'])
              ? InstallOutcome.alreadyConfigured
              : InstallOutcome.noRulesEnabled,
        );
      }
      if (plugins is YamlMap && plugins.isNotEmpty) {
        return const InstallResult(InstallOutcome.otherPluginsPresent);
      }
      if (plugins != null && plugins is! YamlMap) {
        return const InstallResult(InstallOutcome.malformed);
      }
      var editor = YamlEditor(contents);
      var defaults = loadYaml(pluginBlock)['plugins'] as YamlMap;
      if (plugins is YamlMap) {
        editor.update([
          'plugins',
          'dimension_lint',
        ], defaults['dimension_lint']);
      } else {
        editor.update(['plugins'], defaults);
      }
      updated = editor.toString();
    } else {
      return const InstallResult(InstallOutcome.malformed);
    }
    var result = loadYaml(updated);
    if (result is YamlMap &&
        result['plugins'] is YamlMap &&
        hasEnabledRule(result['plugins']['dimension_lint'])) {
      return InstallResult(InstallOutcome.configured, updated);
    }
  } on YamlException {
    return const InstallResult(InstallOutcome.malformed);
  } on AliasException {
    return const InstallResult(InstallOutcome.malformed);
  } on AssertionError {
    // yaml_edit checks that its text edit preserves the original YAML tree.
    return const InstallResult(InstallOutcome.malformed);
  }
  return const InstallResult(InstallOutcome.malformed);
}

/// Whether a plugin entry opts into a rule registered by this package.
bool hasEnabledRule(Object? plugin) {
  if (plugin is! YamlMap) return false;
  var diagnostics = plugin['diagnostics'];
  return createRules().any(
    (rule) => switch (diagnostics) {
      YamlMap() => const {
        true,
        'enable',
        'info',
        'warning',
        'error',
      }.contains(diagnostics[rule.name]),
      YamlList() => diagnostics.contains(rule.name),
      _ => false,
    },
  );
}

/// Guidance shared by the installer and the CI command.
const noRulesHelp =
    'Enable at least one rule under plugins > dimension_lint > '
    'diagnostics, for example raw_box_dimension: true. '
    'If you use a version shorthand, expand it to a mapping with version '
    'and diagnostics.';
