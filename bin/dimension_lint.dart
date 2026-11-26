import 'dart:io';

import 'package:dimension_lint/src/cli.dart';
import 'package:dimension_lint/src/install.dart';

Future<void> main(List<String> arguments) async {
  var parsed = parseArguments(arguments);

  switch (parsed.kind) {
    case CommandKind.help:
      stdout.writeln(usage);
    case CommandKind.version:
      stdout.writeln(packageVersion);
    case CommandKind.rules:
      stdout.writeln(renderRules());
    case CommandKind.invalid:
      stderr.writeln('${parsed.error}\n');
      stderr.writeln(usage);
      exitCode = 64; // EX_USAGE
    case CommandKind.init:
      exitCode = _runInit(parsed.directory);
    case CommandKind.check:
      exitCode = await _runCheck(parsed);
  }
}

int _runInit(String directory) {
  if (!Directory(directory).existsSync()) {
    stderr.writeln("Directory '$directory' does not exist.");
    return 66; // EX_NOINPUT
  }

  // Refuse to configure something that is not a Dart project: without a
  // pubspec the analysis server has no package to analyze, so the block would
  // sit in a file nothing reads.
  if (!File('$directory/pubspec.yaml').existsSync()) {
    stderr.writeln(
      "No pubspec.yaml in '$directory'. Run this from a Dart or Flutter "
      'project.',
    );
    return 66;
  }

  var file = File('$directory/analysis_options.yaml');
  var existing = file.existsSync() ? file.readAsStringSync() : '';
  var result = configurePlugins(existing);

  switch (result.outcome) {
    case InstallOutcome.configured:
      file.writeAsStringSync(result.contents!);
      stdout.writeln('Enabled dimension_lint in ${file.path}.');
      stdout.writeln(
        '\nNext: run `dart pub get`, then restart the Dart Analysis Server\n'
        '(VS Code: "Dart: Restart Analysis Server"). In CI, use\n'
        '`dimension_lint check --fatal-infos` -- `flutter analyze` drops\n'
        'plugin diagnostics.',
      );
      return 0;
    case InstallOutcome.alreadyConfigured:
      stdout.writeln('dimension_lint is already enabled in ${file.path}.');
      return 0;
    case InstallOutcome.noRulesEnabled:
      stderr.writeln(
        'No dimension_lint rules are enabled in ${file.path}. '
        '$noRulesHelp',
      );
      return 78;
    case InstallOutcome.otherPluginsPresent:
      stderr.writeln(
        '${file.path} already has a `plugins:` key for other plugins.\n'
        'Merging into it automatically would rewrite a block you own, so add\n'
        'this under the existing `plugins:` key instead:\n',
      );
      stderr.writeln(
        pluginBlock
            .split('\n')
            .skip(1) // Drop the `plugins:` line; one already exists.
            .join('\n'),
      );
      return 65; // EX_DATAERR
    case InstallOutcome.malformed:
      stderr.writeln(
        'Could not safely configure ${file.path}. Check that the '
        'file and its plugins section are YAML mappings, then re-run.',
      );
      return 65;
  }
}

Future<int> _runCheck(ParsedArguments parsed) async {
  var directory = parsed.directory;
  if (!Directory(directory).existsSync()) {
    stderr.writeln("Directory '$directory' does not exist.");
    return 66;
  }

  var options = File('$directory/analysis_options.yaml');
  var contents = options.existsSync() ? options.readAsStringSync() : null;

  return runCheck(
    parsed: parsed,
    optionsContents: contents,
    onMessage: stderr.writeln,
    // The analyzer is the `dart` running this command, found without
    // consulting PATH -- which both avoids picking up a different SDK and
    // makes recursion impossible, since this starts `dart analyze` rather
    // than this executable.
    executable: Platform.resolvedExecutable,
    runProcess: (executable, arguments) async {
      // inheritStdio so the analyzer's output reaches the terminal exactly as
      // `dart analyze` would print it, colours and all.
      var process = await Process.start(
        executable,
        arguments,
        mode: ProcessStartMode.inheritStdio,
      );
      return process.exitCode;
    },
  );
}
