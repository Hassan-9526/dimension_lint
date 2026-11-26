import 'dart:io';

import 'package:dimension_lint/src/install.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('configurePlugins', () {
    test('appends the block to an empty file', () {
      var result = configurePlugins('');
      expect(result.outcome, InstallOutcome.configured);
      expect(result.contents, pluginBlock);
    });

    test('keeps existing content and its comments', () {
      var result = configurePlugins('''
# Our house style.
include: package:lints/recommended.yaml
''');
      expect(result.outcome, InstallOutcome.configured);
      expect(result.contents, contains('# Our house style.'));
      expect(result.contents, contains('include: package:lints/recommended'));
      expect(result.contents, contains('raw_box_dimension: true'));
    });

    test('produces valid YAML with the plugin enabled', () {
      var result = configurePlugins('analyzer:\n  exclude:\n    - build/**\n');
      var parsed = loadYaml(result.contents!) as YamlMap;
      var plugin = (parsed['plugins'] as YamlMap)['dimension_lint'] as YamlMap;
      expect(plugin['version'], pluginVersionConstraint);
      expect((plugin['diagnostics'] as YamlMap).keys, [
        'raw_box_dimension',
        'raw_edge_insets',
        'raw_font_size',
      ]);
      // The pre-existing key has to survive the append.
      expect(parsed['analyzer'], isA<YamlMap>());
    });

    test('is idempotent', () {
      var once = configurePlugins('').contents!;
      var twice = configurePlugins(once);
      expect(twice.outcome, InstallOutcome.alreadyConfigured);
      expect(twice.contents, isNull);
    });

    for (var value in ['', 'null', '{}']) {
      test('fills empty plugins "$value" once and preserves comments', () {
        var input =
            'plugins: $value # keep this comment\r\n'
            'analyzer: {exclude: [build/**]}\r\n';
        var result = configurePlugins(input);
        expect(result.outcome, InstallOutcome.configured);
        var yaml = loadYaml(result.contents!);
        expect(yaml['analyzer']['exclude'], ['build/**']);
        expect(result.contents, contains('# keep this comment'));
        expect(
          yaml['plugins']['dimension_lint']['version'],
          pluginVersionConstraint,
        );
        expect(
          configurePlugins(result.contents!).outcome,
          InstallOutcome.alreadyConfigured,
        );
      });
    }

    test('preserves deliberate opt-outs and old version constraints', () {
      for (var value in ['false', 'error']) {
        var input =
            'plugins:\n  dimension_lint:\n    version: ^0.2.0\n'
            '    diagnostics: {raw_font_size: $value}';
        var result = configurePlugins(input);
        expect(
          result.outcome,
          value == 'false'
              ? InstallOutcome.noRulesEnabled
              : InstallOutcome.alreadyConfigured,
        );
        expect(result.contents, isNull);
      }
    });

    for (var input in ['plugins:', 'plugins:\nlinter: {}\n', 'plugins: {}\n']) {
      test('configures a bare plugins key in ${input.trim()}', () {
        var result = configurePlugins(input);
        expect(result.outcome, InstallOutcome.configured);
        var parsed = loadYaml(result.contents!);
        expect(parsed['plugins']['dimension_lint']['diagnostics'].length, 3);
        expect(
          configurePlugins(result.contents!).outcome,
          InstallOutcome.alreadyConfigured,
        );
      });
    }

    test('declines invalid mapping shapes without returning writable text', () {
      for (var input in ['[unexpected]', 'plugins: [unexpected]']) {
        var result = configurePlugins(input);
        expect(result.outcome, InstallOutcome.malformed);
        expect(result.contents, isNull);
      }
    });

    test('declines to merge into another plugin block', () {
      var result = configurePlugins('''
plugins:
  some_other_plugin:
    version: ^1.0.0
''');
      expect(result.outcome, InstallOutcome.otherPluginsPresent);
      expect(result.contents, isNull);
    });

    test('reports malformed YAML rather than appending to it', () {
      var result = configurePlugins('analyzer:\n  exclude:\n - "unclosed\n');
      expect(result.outcome, InstallOutcome.malformed);
      expect(result.contents, isNull);
    });
  });

  test('the advertised constraint matches the package version', () {
    // A release that configures an older plugin than itself would silently
    // hand users the previous version.
    var pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    var version = pubspec['version'] as String;
    expect(pluginVersionConstraint, '^$version');
  });
}
