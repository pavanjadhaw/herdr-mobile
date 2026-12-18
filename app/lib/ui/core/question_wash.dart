import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'press.dart';
import 'text_action.dart';
import 'theme.dart';
import 'tokens.dart';

/// How much of a question a [QuestionWash] shows.
enum QuestionWashSize {
  /// Two lines of question and three of subject, and `Read all` when either
  /// is cut: the board card and the pane's answer dock.
  compact,

  /// Everything: the reply sheet and the permission dock.
  full,
}

/// The question a blocked agent asks, on the faint "needs you" wash, and under
/// it what the question is about (the command, the path) in mono: the thing
/// the answer approves is always in front of the thumb that approves it.
///
/// With a subject, the subject is the largest thing on the wash (`Mono.input`)
/// and the question steps back to a secondary line: the person approves the
/// command, and "Do you want to proceed?" says nothing the chips do not. Why:
/// in `Mono.base` under a `Type.prompt` question, the command was smaller
/// than both the question and the answers. Without a subject the question is
/// the thing, and keeps `Type.prompt`.
///
/// [leading] sits before the question (a tool icon), [trailing] after it
/// (room for a button that floats over the wash), and [details] below the
/// subject (evidence or a form the caller lays out itself). With a [footer]
/// (a form's buttons) the question and details scroll above it, which needs
/// a wash with a bounded height.
class QuestionWash extends StatelessWidget {
  const QuestionWash({
    super.key,
    required this.question,
    this.subject,
    this.size = QuestionWashSize.compact,
    this.leading,
    this.trailing,
    this.details,
    this.questionIsHeader = false,
    this.footer,
    this.onReadAll,
    this.onLink,
  });

  final String question;

  /// What the question is about; null or empty when none.
  final String? subject;
  final QuestionWashSize size;
  final Widget? leading;
  final Widget? trailing;
  final Widget? details;
  final Widget? footer;

  /// The question names the screen region (a screen reader's header).
  final bool questionIsHeader;

  /// Opens the whole question where it fits (compact only); `Read all` shows
  /// only when it is set and the text is cut.
  final VoidCallback? onReadAll;

  /// Opens a link tapped in the question (full only); null leaves links as text.
  final ValueChanged<String>? onLink;

  static const _lines = 2;

  /// A compact subject shows one line more than the question: it is what is
  /// approved, and a command often wraps.
  static const _subjectLines = 3;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final compact = size == QuestionWashSize.compact;
    final subject = this.subject ?? '';
    final questionStyle = _questionStyle(subject).copyWith(color: subject.isEmpty ? ds.text : ds.textSecondary);
    final subjectStyle = _subjectStyle.copyWith(color: ds.text);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);

    Widget text(BoxConstraints? box) {
      final cut = box != null && cuts(question, subject, box.maxWidth, scaler, direction);
      // In full, a link in the question opens on a tap; compact stays one tap
      // target (the card or dock opens the whole question).
      final onLink = this.onLink;
      Widget q = compact || onLink == null
          ? Text(
              question,
              maxLines: compact ? _lines : null,
              overflow: compact ? TextOverflow.ellipsis : null,
              style: questionStyle,
            )
          : _LinkedText(question, style: questionStyle, linkColor: ds.accent, onLink: onLink);
      if (questionIsHeader) q = Semantics(header: true, child: q);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          q,
          if (subject.isNotEmpty) ...[
            const SizedBox(height: Gap.xs),
            Text(
              subject,
              maxLines: compact ? _subjectLines : null,
              overflow: compact ? TextOverflow.ellipsis : null,
              style: subjectStyle,
            ),
          ],
          if (cut) TextAction(label: 'Read all', onTap: onReadAll!),
        ],
      );
    }

    final measure = compact && onReadAll != null;
    final details = this.details;
    final footer = this.footer;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (leading != null) ...[
              Padding(
                padding: const EdgeInsets.only(top: Gap.hair),
                child: leading,
              ),
              const SizedBox(width: Gap.sm),
            ],
            Expanded(child: measure ? LayoutBuilder(builder: (context, box) => text(box)) : text(null)),
            ?trailing,
          ],
        ),
        ?details,
      ],
    );
    return Container(
      constraints: const BoxConstraints(minHeight: kMinTap),
      padding: const EdgeInsets.all(Gap.md),
      decoration: BoxDecoration(color: ds.blockedWash, borderRadius: BorderRadius.circular(Radii.sm)),
      child: footer == null
          ? body
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(child: SingleChildScrollView(child: body)),
                footer,
              ],
            ),
    );
  }

  static TextStyle _questionStyle(String subject) => subject.isEmpty ? Type.prompt : Type.secondaryStrong;
  static const _subjectStyle = Mono.input;

  /// Whether a compact wash cuts [question] or [subject] at a text [width]
  /// (and so shows `Read all` as its last row). For a caller that places
  /// something on the wash's last line (the board card's `Reply…`).
  static bool cuts(String question, String? subject, double width, TextScaler scaler, TextDirection direction) {
    final s = subject ?? '';
    return _cut(question, _questionStyle(s), width, scaler, direction, _lines) ||
        (s.isNotEmpty && _cut(s, _subjectStyle, width, scaler, direction, _subjectLines));
  }

  static bool _cut(String text, TextStyle style, double width, TextScaler scaler, TextDirection direction, int lines) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: lines,
      textScaler: scaler,
      textDirection: direction,
    )..layout(maxWidth: width);
    final cut = painter.didExceedMaxLines;
    painter.dispose();
    return cut;
  }
}

/// [text] with its `http(s)` links underlined and opened on a tap.
class _LinkedText extends StatefulWidget {
  const _LinkedText(this.text, {required this.style, required this.linkColor, required this.onLink});

  final String text;
  final TextStyle style;
  final Color linkColor;
  final ValueChanged<String> onLink;

  @override
  State<_LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<_LinkedText> {
  static final _url = RegExp(r'https?://[^\s<>"`]+');

  /// Closing punctuation after a link belongs to the sentence, not the address.
  static final _trailing = RegExp(r"[.,;:!?)\]']+$");

  final _taps = <TapGestureRecognizer>[];

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final text = widget.text;
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in _url.allMatches(text)) {
      final url = m[0]!.replaceFirst(_trailing, '');
      final tap = TapGestureRecognizer()..onTap = () => widget.onLink(url);
      _taps.add(tap);
      spans
        ..add(TextSpan(text: text.substring(at, m.start)))
        ..add(
          TextSpan(
            text: url,
            style: widget.style.copyWith(color: widget.linkColor, decoration: TextDecoration.underline),
            recognizer: tap,
          ),
        );
      at = m.start + url.length;
    }
    spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(children: spans), style: widget.style);
  }
}
