import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:dimension_lint/src/rules/raw_box_dimension.dart';
import 'package:dimension_lint/src/rules/raw_edge_insets.dart';
import 'package:dimension_lint/src/rules/raw_font_size.dart';

/// Every rule this package defines, in the order they are registered.
///
/// The single source of truth for the rule set: the plugin registers these
/// with the analysis server, and `dimension_lint rules` describes the same
/// instances, so the command cannot drift from what actually runs.
///
/// Returns new instances on each call because [AnalysisRule]s are stateful
/// once registered against a context.
List<AnalysisRule> createRules() => [
  RawBoxDimension(),
  RawEdgeInsets(),
  RawFontSize(),
];
