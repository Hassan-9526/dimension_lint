import 'dart:io';

import 'package:dimension_lint/src/cli.dart';
import 'package:dimension_lint/src/install.dart';
import 'package:dimension_lint/src/rule_registry.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('parseArguments', () {
    test('no arguments prints usage', () {
      expect(parseArguments([]).kind, CommandKind.help);
    });

    test('recognizes --help and -h', () {
      expect(parseArguments(['--help']).kind, CommandKind.help);
      expect(parseArguments(['-h']).kind, CommandKind.help);
    });

    test('recognizes --version', () {
      expect(parseArguments(['--version']).kind, CommandKind.version);
    });

    test('recognizes each command', () {
      expect(parseArguments(['init']).kind, CommandKind.init);
      expect(parseArguments(['check']).kind, CommandKind.check);
      expect(parseArguments(['rules']).kind, CommandKind.rules);
    });

    test('rejects an unknown command', () {
      var parsed = parseArguments(['lint']);
      expect(parsed.kind, CommandKind.invalid);
      expect(parsed.error, contains("Unknown command 'lint'"));
    });

    test('rejects a leading option that is not --help or --version', () {
      var parsed = parseArguments(['--fatal-infos']);
      expect(parsed.kind, CommandKind.invalid);
      expect(parsed.error, contains('--fatal-infos'));
    });

    test('defaults the directory to the current one', () {
      expect(parseArguments(['init']).directory, '.');
      expect(parseArguments(['check']).directory, '.');
    });

    test('reads -C and --directory', () {
      expect(parseArguments(['init', '-C', 'app']).directory, 'app');
      expect(parseArguments(['check', '--directory', 'app']).directory, 'app');
    });

    test('reports a directory flag with no value', () {
      var parsed = parseArguments(['check', '-C']);
      expect(parsed.kind, CommandKind.invalid);
      expect(parsed.error, contains('requires a directory'));
    });

    test('rejects stray arguments to init, which forwards nothing', () {
      var parsed = parseArguments(['init', '--fatal-infos']);
      expect(parsed.kind, CommandKind.invalid);
    });

    test('rejects arguments to rules', () {
      expect(parseArguments(['rules', 'extra']).kind, CommandKind.invalid);
    });
  });

  group('argument forwarding', () {
    test('forwards analyzer flags verbatim', () {
      var parsed = parseArguments([
        'check',
        '--fatal-infos',
        '--fatal-warnings',
      ]);
      expect(parsed.forwarded, ['--fatal-infos', '--fatal-warnings']);
    });

    test('forwards flags it has never heard of', () {
      // The analyzer owns this option set; an unknown flag has to reach it
      // rather than being rejected here.
      var parsed = parseArguments(['check', '--some-future-flag=1']);
      expect(parsed.forwarded, ['--some-future-flag=1']);
    });

    test('keeps the directory out of the forwarded flags', () {
      var parsed = parseArguments(['check', '-C', 'app', '--fatal-infos']);
      expect(parsed.forwarded, ['--fatal-infos']);
      expect(parsed.directory, 'app');
    });

    test('builds the analyze command with the directory last', () {
      var parsed = parseArguments(['check', '-C', 'app', '--fatal-infos']);
      expect(analyzeArguments(parsed), ['analyze', '--fatal-infos', 'app']);
    });

    test('builds a bare analyze command when nothing is forwarded', () {
      expect(analyzeArguments(parseArguments(['check'])), ['analyze', '.']);
    });
  });

  group('inspectConfiguration', () {
    test('finds the plugin when it is enabled', () {
      var contents = '''
plugins:
  dimension_lint:
    version: ^0.3.0
    diagnostics: {raw_edge_insets: true}
''';
      expect(inspectConfiguration(contents), PluginConfiguration.enabled);
    });

    test('reports absent when there is no analysis_options.yaml', () {
      expect(inspectConfiguration(null), PluginConfiguration.absent);
    });

    test('reports absent for an empty file', () {
      expect(inspectConfiguration(''), PluginConfiguration.absent);
    });

    test('reports absent when another plugin is configured', () {
      var contents = '''
plugins:
  some_other_plugin:
    version: ^1.0.0
''';
      expect(inspectConfiguration(contents), PluginConfiguration.absent);
    });

    test('reports indeterminate when the file uses include', () {
      var contents = 'include: package:lints/recommended.yaml\n';
      expect(inspectConfiguration(contents), PluginConfiguration.indeterminate);
    });

    test('prefers a present plugin over an include', () {
      var contents = '''
include: package:lints/recommended.yaml
plugins:
  dimension_lint:
    version: ^0.3.0
    diagnostics: {raw_edge_insets: warning}
''';
      expect(inspectConfiguration(contents), PluginConfiguration.enabled);
    });

    test('reports indeterminate for malformed YAML', () {
      // Refusing to analyze over a YAML error the analyzer will report
      // anyway would hide the better message.
      expect(
        inspectConfiguration('plugins:\n - "unclosed\n'),
        PluginConfiguration.indeterminate,
      );
    });

    for (var setting in ['true', 'info', 'warning', 'error']) {
      test('allows one selected rule at $setting', () {
        var contents =
            'plugins:\n  dimension_lint:\n    diagnostics:\n'
            '      raw_font_size: $setting\n      raw_box_dimension: false';
        expect(inspectConfiguration(contents), PluginConfiguration.enabled);
      });
    }
  });

  group('runCheck', () {
    /// Records what [runCheck] would have executed.
    ({List<String> messages, List<List<String>> invocations}) recorder() =>
        (messages: <String>[], invocations: <List<String>>[]);

    test('propagates the analyzer exit code unchanged', () async {
      for (var code in [0, 1, 2, 3, 255]) {
        var code0 = await runCheck(
          parsed: parseArguments(['check']),
          optionsContents: pluginBlock,
          onMessage: (_) {},
          executable: 'dart',
          runProcess: (_, _) async => code,
        );
        expect(code0, code, reason: 'exit code $code should pass through');
      }
    });

    test('runs the analyzer with the forwarded flags', () async {
      var log = recorder();
      await runCheck(
        parsed: parseArguments(['check', '-C', 'app', '--fatal-infos']),
        optionsContents: pluginBlock,
        onMessage: log.messages.add,
        executable: '/sdk/bin/dart',
        runProcess: (executable, arguments) async {
          expect(executable, '/sdk/bin/dart');
          log.invocations.add(arguments);
          return 0;
        },
      );
      expect(log.invocations, [
        ['analyze', '--fatal-infos', 'app'],
      ]);
    });

    test(
      'warns and analyzes when an include may configure the plugin',
      () async {
        var log = recorder();
        var ran = false;
        var code = await runCheck(
          parsed: parseArguments(['check']),
          optionsContents: 'include: package:lints/recommended.yaml\nlinter:\n',
          onMessage: log.messages.add,
          executable: 'dart',
          runProcess: (_, _) async {
            ran = true;
            return 0;
          },
        );
        // `include:` is indeterminate, so this one analyzes with a warning.
        expect(ran, isTrue);
        expect(code, 0);
        expect(log.messages.single, contains('could not confirm'));
      },
    );

    test('exits EX_CONFIG without analyzing when there is no config', () async {
      var log = recorder();
      var ran = false;
      var code = await runCheck(
        parsed: parseArguments(['check']),
        optionsContents: null,
        onMessage: log.messages.add,
        executable: 'dart',
        runProcess: (_, _) async {
          ran = true;
          return 0;
        },
      );
      expect(code, 78);
      expect(ran, isFalse, reason: 'a clean exit 0 would be misleading');
      expect(log.messages.single, contains('dimension_lint init'));
    });

    test('analyzes when the plugin is enabled', () async {
      var ran = false;
      var code = await runCheck(
        parsed: parseArguments(['check']),
        optionsContents: pluginBlock,
        onMessage: (message) => fail('unexpected message: $message'),
        executable: 'dart',
        runProcess: (_, _) async {
          ran = true;
          return 1;
        },
      );
      expect(ran, isTrue);
      expect(code, 1);
    });

    for (var entry in [
      '^0.2.0',
      '{path: ../}',
      '{diagnostics: {}}',
      '{diagnostics: {raw_font_size: false, raw_box_dimension: disable}}',
      '{diagnostics: {unknown_rule: true}}',
    ]) {
      test(
        'returns EX_CONFIG without invoking the analyzer for $entry',
        () async {
          var messages = <String>[];
          var code = await runCheck(
            parsed: parseArguments(['check', '--fatal-infos']),
            optionsContents: 'plugins:\n  dimension_lint: $entry\n',
            onMessage: messages.add,
            runProcess: (_, _) => fail('unexpected analyzer invocation'),
            executable: 'dart',
          );
          expect(code, 78);
          expect(messages.single, contains('raw_box_dimension: true'));
        },
      );
    }
  });

  group('rules', () {
    test('describes every registered rule', () {
      var output = renderRules();
      for (var rule in createRules()) {
        expect(output, contains(rule.name));
        expect(output, contains(rule.description));
      }
    });

    test('covers the rules the plugin registers', () {
      expect(createRules().map((r) => r.name), [
        'raw_box_dimension',
        'raw_edge_insets',
        'raw_font_size',
      ]);
    });
  });

  group('messages', () {
    test('the missing-configuration help names the fix', () {
      var message = configurationHelp('.');
      expect(message, contains('dimension_lint init'));
      expect(message, contains('raw_box_dimension: true'));
      expect(message, contains('still exit 0'));
    });

    test('usage documents the forwarded analyzer flags', () {
      expect(usage, contains('--fatal-infos'));
      expect(usage, contains('--fatal-warnings'));
    });
  });

  test('the reported version matches the pubspec', () {
    var pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    expect(packageVersion, pubspec['version']);
  });
}
