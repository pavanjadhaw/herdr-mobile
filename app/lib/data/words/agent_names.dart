import '../acp/agent_host.dart' show agentRouteById;
import '../models/herdr_models.dart' show Pane;

/// What the person reads for an agent kind, everywhere: the board, a pane's
/// bar, a session's bar, a composer hint, a notification. One name per agent:
/// `Claude Code`, `Codex`, `omp`, `pi`. A kind herdr does not know is shown as
/// it came; a pane with no agent is a `Shell`.
///
/// `omp` and `pi` are lower case by their own choice, so a sentence never
/// starts with one ("Not installed on studio-mac", not "omp is not installed").
String agentName(String? id) {
  final kind = id?.trim() ?? '';
  if (kind.isEmpty) return 'Shell';
  return agentRouteById(kind)?.label ?? kind;
}

/// What the person reads for the agent in [pane]: the name its hook reported
/// (`display_agent`), else the detected kind's [agentName]. For words only;
/// logic keys on [Pane.agent].
String agentLabelOf(Pane pane) => pane.displayAgent ?? agentName(pane.agent);

final _claudeModelId = RegExp(r'^claude-(opus|sonnet|haiku)-(\d+)-(\d+)(?:-\d{8})?$');
final _grokModelId = RegExp(r'^(?:cursor-)?grok-([\d.]+)');

/// A model id as people say it: `claude-opus-5-5` is `Opus 5.5`, the words
/// Claude Code itself uses, `grok-4.7-low-fast` is `Grok 4.7` (as the
/// desktop's sidebar); an id of another shape stays as it is.
String modelName(String id) {
  if (_claudeModelId.firstMatch(id) case final m?) {
    final family = m[1]!;
    return '${family[0].toUpperCase()}${family.substring(1)} ${m[2]}.${m[3]}';
  }
  if (_grokModelId.firstMatch(id) case final m?) return 'Grok ${m[1]}';
  return id;
}

/// An agent and the model its session uses, as rows and the Work sheet say
/// them: `claude · opus 5.5`, `codex · gpt-6.3-astra`, the agent's key alone
/// when the model is not known. Lower case by the owner's choice (desktop
/// b47b90b), unlike [agentName]'s words.
String agentModelWords(String kind, String? model) =>
    [kind.toLowerCase(), if (model != null) modelName(model).toLowerCase()].join(' · ');
