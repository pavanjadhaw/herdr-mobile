// Links in the reply sheet's terminal preview: a URL the terminal wrapped over
// lines opens whole from either piece, and prose after a short line stays text.
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/ui/features/agents/reply_sheet.dart';

void main() {
  wrappedShortOfTheEdge();
  test('a URL wrapped at the right edge is one link over both lines', () {
    final links = previewLinks([
      '  see https://github.com/pavanjadhaw/herdr-mob',
      '  ile/actions/runs/1. Then it is done, and on',
      '  the phone too.                               ',
    ]);
    expect(links, [
      (line: 0, start: 6, end: 46, url: 'https://github.com/pavanjadhaw/herdr-mobile/actions/runs/1'),
      (line: 1, start: 2, end: 20, url: 'https://github.com/pavanjadhaw/herdr-mobile/actions/runs/1'),
    ]);
  });

  test('a URL ending a short line does not swallow the next line', () {
    final links = previewLinks([
      '  a long line of prose that sets the pane width here',
      '  open https://x.dev/a',
      '  next',
    ]);
    expect(links.map((l) => (l.line, l.url)), [(1, 'https://x.dev/a')]);
  });

  test('two URLs on one line, closing punctuation left out', () {
    final links = previewLinks(['(https://a.dev/x), http://b.dev/y.']);
    expect(links.map((l) => l.url), ['https://a.dev/x', 'http://b.dev/y']);
  });
}

void wrappedShortOfTheEdge() {
  test('a URL broken after https:// short of the edge is joined', () {
    final links = previewLinks([
      '  a long line of prose that sets the pane width here, well past the url',
      '  approval from you yet: https://',
      '  claude.ai/artifact/HPsDr3R1WU6C3FT885dtVi',
      '  Next step.',
    ]);
    expect(links.map((l) => (l.line, l.url)), [
      (1, 'https://claude.ai/artifact/HPsDr3R1WU6C3FT885dtVi'),
      (2, 'https://claude.ai/artifact/HPsDr3R1WU6C3FT885dtVi'),
    ]);
  });

  test('a finished URL ending a sentence does not join the next line', () {
    final links = previewLinks([
      '  a long line of prose that sets the pane width here, well past the url',
      '  see https://x.dev/a.',
      '  Then go on',
      '  Server at http://localhost:3000',
      '  Ready in 2s',
    ]);
    expect(links.map((l) => (l.line, l.url)), [(1, 'https://x.dev/a'), (3, 'http://localhost:3000')]);
  });
}
