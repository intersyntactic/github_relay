/// The text a GitHub comment says, read from its Markdown without rendering
/// it, in time linear in its length.
library;

/// The text of [markdown], GitHub-flavoured Markdown, that GitHub would show
/// as said: everything outside code, quotes, links, images, HTML comments
/// and the HTML elements GitHub's mention filter skips. A space stands
/// wherever markup or hidden text was, so the words either side stay apart.
///
/// It reads the part of CommonMark that decides what is hidden: fenced and
/// indented code, block quotes with their lazy lines, list items' indents,
/// HTML comment and `<pre>`/`<script>`/`<style>`/`<textarea>` blocks, code
/// spans, inline HTML, links and images, inline or by a reference the
/// comment defines. Emphasis marks become spaces; entities stay as written.
///
/// Every line is classified once, every paragraph is walked once, and every
/// search for a closer resumes where the last one of its kind stopped, so no
/// input costs more than a constant per character. Nothing recurses.
String textSaidIn(String markdown) {
  // Inline text is read once the whole comment is classified, since a link
  // can name a definition that comes after it.
  final inline = <String>[];
  final references = <String>{};
  final paragraph = StringBuffer();
  void sayInline(String text) {
    if (text.isNotEmpty) inline.add(text);
  }

  void endParagraph() {
    sayInline(paragraph.toString());
    paragraph.clear();
  }

  // Content columns of the open list items, innermost last.
  final lists = <int>[];
  _Fence? fence;
  String? htmlBlockEnd;
  var inParagraph = false;
  var inQuoteParagraph = false;

  for (final raw in markdown.split('\n')) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;

    if (htmlBlockEnd case final end?) {
      final at = _indexOfIgnoringAsciiCase(line, end, 0);
      if (at >= 0) {
        sayInline(line.substring(at + end.length));
        htmlBlockEnd = null;
      }
      continue;
    }

    final (:column, :at) = _indentEnd(line, 0, 0);
    final blank = at == line.length;

    if (fence case final open?) {
      if (blank || column >= open.container) {
        if (!blank &&
            column - open.container < 4 &&
            _closesFence(line, at, open)) {
          fence = null;
        }
        continue;
      }
      fence = null;
    }

    if (blank) {
      endParagraph();
      inParagraph = false;
      inQuoteParagraph = false;
      continue;
    }

    final startsBlock = _interruptsParagraph(line, at);
    while (lists.isNotEmpty && column < lists.last) {
      if (inParagraph && !startsBlock) break;
      lists.removeLast();
    }

    var position = at;
    var col = column;
    var container = lists.isEmpty ? 0 : lists.last;
    var firstOnLine = true;
    while (true) {
      if (col - container >= 4) {
        if (inParagraph && firstOnLine) {
          // An indented line can't interrupt a paragraph: it continues it.
          paragraph
            ..write(line.substring(position))
            ..write('\n');
        } else if (!inQuoteParagraph) {
          // Indented code. A lazy line of a quoted paragraph is hidden too.
          endParagraph();
          inParagraph = false;
        }
        break;
      }
      if (position == line.length) break;
      final c = line.codeUnitAt(position);
      if (c == _gt) {
        endParagraph();
        inParagraph = false;
        inQuoteParagraph = _quoteOpensParagraph(line, position);
        break;
      }
      if (_fenceAt(line, position) case (final char, final length)?) {
        endParagraph();
        fence = (char: char, length: length, container: container);
        inParagraph = false;
        inQuoteParagraph = false;
        break;
      }
      if (_htmlBlockEndFor(line, position) case (final end, final from)?) {
        endParagraph();
        inParagraph = false;
        inQuoteParagraph = false;
        final closed = _indexOfIgnoringAsciiCase(line, end, from);
        if (closed >= 0) {
          sayInline(line.substring(closed + end.length));
        } else {
          htmlBlockEnd = end;
        }
        break;
      }
      if (firstOnLine && _isThematicBreak(line, position)) {
        endParagraph();
        inParagraph = false;
        inQuoteParagraph = false;
        break;
      }
      if (_headingTextAt(line, position) case final text?) {
        endParagraph();
        sayInline(line.substring(text));
        inParagraph = false;
        inQuoteParagraph = false;
        break;
      }
      if (_listMarkerEnd(line, position) case final markerEnd?
          when !(firstOnLine && (inParagraph || inQuoteParagraph)) ||
              _listItemInterrupts(line, position, markerEnd)) {
        endParagraph();
        inParagraph = false;
        inQuoteParagraph = false;
        final markerColumn = col + (markerEnd - position);
        final content = _indentEnd(line, markerEnd, markerColumn);
        final spaces = content.column - markerColumn;
        final contentColumn = content.at == line.length || spaces > 4
            ? markerColumn + 1
            : content.column;
        lists.add(contentColumn);
        position = content.at;
        col = content.column;
        container = contentColumn;
        firstOnLine = false;
        continue;
      }
      if (inQuoteParagraph) break;
      if (!inParagraph) {
        if (_referenceDefinitionAt(line, position) case final label?) {
          references.add(_normalisedLabel(label));
          break;
        }
      }
      paragraph
        ..write(line.substring(position))
        ..write('\n');
      inParagraph = true;
      break;
    }
  }
  endParagraph();
  final said = StringBuffer();
  for (final text in inline) {
    _sayInline(text, references, said);
    said.write('\n');
  }
  return said.toString();
}

typedef _Fence = ({int char, int length, int container});

const _tab = 0x09;
const _newline = 0x0A;
const _space = 0x20;
const _bang = 0x21;
const _hash = 0x23;
const _openParen = 0x28;
const _closeParen = 0x29;
const _star = 0x2A;
const _plus = 0x2B;
const _dash = 0x2D;
const _dot = 0x2E;
const _slash = 0x2F;
const _colon = 0x3A;
const _lt = 0x3C;
const _gt = 0x3E;
const _openBracket = 0x5B;
const _backslash = 0x5C;
const _closeBracket = 0x5D;
const _underscore = 0x5F;
const _backtick = 0x60;
const _tilde = 0x7E;

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isAsciiLetter(int c) => (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A;
bool _isAsciiAlphanumeric(int c) => _isDigit(c) || _isAsciiLetter(c);
bool _isSpaceOrTab(int c) => c == _space || c == _tab;
bool _isAsciiPunctuation(int c) =>
    (c >= 0x21 && c <= 0x2F) ||
    (c >= 0x3A && c <= 0x40) ||
    (c >= 0x5B && c <= 0x60) ||
    (c >= 0x7B && c <= 0x7E);

/// Where the spaces and tabs from [at] end in [line], and the column there,
/// a tab moving to the next multiple of four.
({int column, int at}) _indentEnd(String line, int at, int column) {
  var i = at;
  var col = column;
  while (i < line.length) {
    final c = line.codeUnitAt(i);
    if (c == _space) {
      col++;
    } else if (c == _tab) {
      col += 4 - col % 4;
    } else {
      break;
    }
    i++;
  }
  return (column: col, at: i);
}

/// Whether the text from [at] starts a block that ends a paragraph rather
/// than continuing it lazily. Reads [line] at most a few times over.
bool _interruptsParagraph(String line, int at) =>
    line.codeUnitAt(at) == _gt ||
    _fenceAt(line, at) != null ||
    _htmlBlockEndFor(line, at) != null ||
    _headingTextAt(line, at) != null ||
    switch (_listMarkerEnd(line, at)) {
      final markerEnd? => _listItemInterrupts(line, at, markerEnd),
      null => false,
    } ||
    _isThematicBreak(line, at);

/// Whether the list item whose marker runs from [at] to [markerEnd] can
/// interrupt a paragraph: it has content, and an ordered one starts at 1.
bool _listItemInterrupts(String line, int at, int markerEnd) {
  if (_indentEnd(line, markerEnd, 0).at == line.length) return false;
  if (!_isDigit(line.codeUnitAt(at))) return true;
  return int.parse(line.substring(at, markerEnd - 1)) == 1;
}

/// The fence character and run length when a code fence opens at [at].
/// A backtick fence's info string holds no backtick.
(int, int)? _fenceAt(String line, int at) {
  final c = line.codeUnitAt(at);
  if (c != _backtick && c != _tilde) return null;
  var end = at;
  while (end < line.length && line.codeUnitAt(end) == c) {
    end++;
  }
  final length = end - at;
  if (length < 3) return null;
  if (c == _backtick && line.indexOf('`', end) >= 0) return null;
  return (c, length);
}

/// Whether the text from [at] closes [fence]: a run of its character at
/// least as long, then only spaces.
bool _closesFence(String line, int at, _Fence fence) {
  var end = at;
  while (end < line.length && line.codeUnitAt(end) == fence.char) {
    end++;
  }
  if (end - at < fence.length) return false;
  return _indentEnd(line, end, 0).at == line.length;
}

/// The elements whose block hides everything up to its end tag.
const _rawHtmlBlocks = ['pre', 'script', 'style', 'textarea'];

/// The end marker, lower case, of an HTML block that opens at [at] and hides
/// what it holds, and where to look for it: an HTML comment, or one of
/// [_rawHtmlBlocks].
(String, int)? _htmlBlockEndFor(String line, int at) {
  if (line.codeUnitAt(at) != _lt) return null;
  if (line.startsWith('<!--', at)) return ('-->', at + 4);
  for (final name in _rawHtmlBlocks) {
    final end = at + 1 + name.length;
    if (_startsWithIgnoringAsciiCase(line, name, at + 1) &&
        (end == line.length ||
            _isSpaceOrTab(line.codeUnitAt(end)) ||
            line.codeUnitAt(end) == _gt)) {
      return ('</$name>', end);
    }
  }
  return null;
}

/// Whether [line] from [at] is three or more of one of `*`, `-` and `_`,
/// with only spaces between.
bool _isThematicBreak(String line, int at) {
  final c = line.codeUnitAt(at);
  if (c != _star && c != _dash && c != _underscore) return false;
  var count = 0;
  for (var i = at; i < line.length; i++) {
    final d = line.codeUnitAt(i);
    if (d == c) {
      count++;
    } else if (!_isSpaceOrTab(d)) {
      return false;
    }
  }
  return count >= 3;
}

/// Where an ATX heading's text starts, when one opens at [at].
int? _headingTextAt(String line, int at) {
  var end = at;
  while (end < line.length && end - at < 7 && line.codeUnitAt(end) == _hash) {
    end++;
  }
  final level = end - at;
  if (level == 0 || level > 6) return null;
  if (end < line.length && !_isSpaceOrTab(line.codeUnitAt(end))) return null;
  return end;
}

/// Where a list item's marker ends, when one opens at [at]: `-`, `+` or `*`,
/// or one to nine digits and `.` or `)`, then a space, a tab or the line's
/// end.
int? _listMarkerEnd(String line, int at) {
  final c = line.codeUnitAt(at);
  var end = at;
  if (c == _dash || c == _plus || c == _star) {
    end = at + 1;
  } else {
    while (end < line.length &&
        end - at < 10 &&
        _isDigit(line.codeUnitAt(end))) {
      end++;
    }
    final digits = end - at;
    if (digits == 0 || digits > 9 || end == line.length) return null;
    final d = line.codeUnitAt(end);
    if (d != _dot && d != _closeParen) return null;
    end++;
  }
  if (end < line.length && !_isSpaceOrTab(line.codeUnitAt(end))) return null;
  return end;
}

/// Whether the quote opening at [at] holds paragraph text, which a following
/// line can continue lazily: past its `>`s and list markers, the line has
/// text that isn't a fence or heading.
bool _quoteOpensParagraph(String line, int at) {
  var i = at;
  while (true) {
    i = _indentEnd(line, i, 0).at;
    if (i == line.length) return false;
    if (line.codeUnitAt(i) == _gt) {
      i++;
      continue;
    }
    if (_listMarkerEnd(line, i) case final end?) {
      i = end;
      continue;
    }
    return _fenceAt(line, i) == null && _headingTextAt(line, i) == null;
  }
}

/// The longest label a link reference may have.
const _maxLabelLength = 999;

/// The label of the link reference definition that fills [line] from [at],
/// or null when it isn't one: `[label]:`, a destination, and optionally a
/// quoted or parenthesised title, with nothing after. The label holds no
/// bracket. A destination or title on a following line isn't read.
String? _referenceDefinitionAt(String line, int at) {
  if (line.codeUnitAt(at) != _openBracket) return null;
  final limit = at + 1 + _maxLabelLength;
  var close = -1;
  for (var i = at + 1; i < line.length && i <= limit; i++) {
    final c = line.codeUnitAt(i);
    if (c == _openBracket) return null;
    if (c == _closeBracket) {
      close = i;
      break;
    }
  }
  if (close <= at + 1 ||
      close + 1 >= line.length ||
      line.codeUnitAt(close + 1) != _colon) {
    return null;
  }
  final destination = _indentEnd(line, close + 2, 0).at;
  if (destination == line.length) return null;
  var destinationEnd = destination;
  if (line.codeUnitAt(destination) == _lt) {
    destinationEnd = line.indexOf('>', destination);
    if (destinationEnd < 0) return null;
    destinationEnd++;
  } else {
    while (destinationEnd < line.length &&
        !_isSpaceOrTab(line.codeUnitAt(destinationEnd))) {
      destinationEnd++;
    }
  }
  final title = _indentEnd(line, destinationEnd, 0).at;
  if (title == line.length) return line.substring(at + 1, close);
  if (title == destinationEnd) return null;
  final closer = switch (line.codeUnitAt(title)) {
    0x22 => 0x22, // "
    0x27 => 0x27, // '
    _openParen => _closeParen,
    _ => -1,
  };
  var end = line.length;
  while (end > title + 1 && _isSpaceOrTab(line.codeUnitAt(end - 1))) {
    end--;
  }
  return closer >= 0 && end > title + 1 && line.codeUnitAt(end - 1) == closer
      ? line.substring(at + 1, close)
      : null;
}

final _whitespace = RegExp(r'\s+');

/// [label] as CommonMark matches labels: trimmed, each run of whitespace a
/// single space, without case.
String _normalisedLabel(String label) =>
    label.trim().split(_whitespace).join(' ').toLowerCase();

/// Whether [pattern] (ASCII, lower case) starts in [s] at [at], ignoring
/// ASCII case.
bool _startsWithIgnoringAsciiCase(String s, String pattern, int at) {
  if (at + pattern.length > s.length) return false;
  for (var j = 0; j < pattern.length; j++) {
    final c = s.codeUnitAt(at + j);
    final p = pattern.codeUnitAt(j);
    if (c != p && !(_isAsciiLetter(p) && (c | 0x20) == p)) return false;
  }
  return true;
}

/// Where [pattern] (ASCII, lower case) next starts in [s] at or after
/// [from], ignoring ASCII case, or -1.
int _indexOfIgnoringAsciiCase(String s, String pattern, int from) {
  final last = s.length - pattern.length;
  for (var i = from; i <= last; i++) {
    var j = 0;
    while (j < pattern.length) {
      final c = s.codeUnitAt(i + j);
      final p = pattern.codeUnitAt(j);
      if (c != p && !(_isAsciiLetter(p) && (c | 0x20) == p)) break;
      j++;
    }
    if (j == pattern.length) return i;
  }
  return -1;
}

/// The next place [_pattern] starts in [_s], for searches whose starting
/// points only move forward: an answer found from one point stands for every
/// later point up to it, and "none" stands for every later point, so no
/// stretch of [_s] is searched twice.
final class _NextFinder {
  _NextFinder(this._s, this._pattern);

  final String _s;
  final String _pattern;
  int _lastFrom = -1;
  int _lastFound = -1;

  /// Where [_pattern] next starts at or after [from], ignoring ASCII case,
  /// or -1.
  int from(int from) {
    if (_lastFrom >= 0 &&
        from >= _lastFrom &&
        (_lastFound < 0 || _lastFound >= from)) {
      return _lastFound;
    }
    _lastFrom = from;
    return _lastFound = _indexOfIgnoringAsciiCase(_s, _pattern, from);
  }
}

/// The runs of backticks in a paragraph, by length, each length with a
/// cursor that only moves forward.
final class _BacktickRuns {
  _BacktickRuns(String s) {
    var i = 0;
    while (i < s.length) {
      if (s.codeUnitAt(i) != _backtick) {
        i++;
        continue;
      }
      final start = i;
      while (i < s.length && s.codeUnitAt(i) == _backtick) {
        i++;
      }
      (_startsByLength[i - start] ??= []).add(start);
    }
  }

  final _startsByLength = <int, List<int>>{};
  final _cursors = <int, int>{};

  /// Where the first run of exactly [length] backticks after [at] starts,
  /// or -1.
  int closerAfter(int at, int length) {
    final starts = _startsByLength[length];
    if (starts == null) return -1;
    var cursor = _cursors[length] ?? 0;
    while (cursor < starts.length && starts[cursor] <= at) {
      cursor++;
    }
    _cursors[length] = cursor;
    return cursor < starts.length ? starts[cursor] : -1;
  }
}

/// The `)` that closes each `(` in a paragraph, paired by nesting in one
/// pass, backslash-escaped ones left out. Built on first use.
final class _Parentheses {
  _Parentheses(this._s);

  final String _s;
  List<int>? _closers;

  /// Where the `)` closing the `(` at [open] is, or -1 when none does.
  int closerOf(int open) => (_closers ??= _pair())[open];

  List<int> _pair() {
    final closers = List.filled(_s.length, -1);
    final opens = <int>[];
    var i = 0;
    while (i < _s.length) {
      final c = _s.codeUnitAt(i);
      if (c == _backslash &&
          i + 1 < _s.length &&
          _isAsciiPunctuation(_s.codeUnitAt(i + 1))) {
        i += 2;
        continue;
      }
      if (c == _openParen) {
        opens.add(i);
      } else if (c == _closeParen && opens.isNotEmpty) {
        closers[opens.removeLast()] = i;
      }
      i++;
    }
    return closers;
  }
}

/// Where each run of whitespace in a paragraph ends, and where the next one
/// starts, from every position: one backward pass, built on first use, so
/// links that share a destination's whitespace never walk it again.
final class _Whitespace {
  _Whitespace(this._s);

  final String _s;
  ({List<int> runEnd, List<int> next})? _table;

  /// Where the whitespace from [at] ends: [at] itself when none is there.
  int endFrom(int at) => at >= _s.length ? _s.length : _built.runEnd[at];

  /// Where the next space, tab or line end at or after [at] is, or -1.
  int nextFrom(int at) => at >= _s.length ? -1 : _built.next[at];

  ({List<int> runEnd, List<int> next}) get _built => _table ??= _build();

  ({List<int> runEnd, List<int> next}) _build() {
    final runEnd = List.filled(_s.length, 0);
    final next = List.filled(_s.length, -1);
    var end = _s.length;
    var nextWhitespace = -1;
    for (var i = _s.length - 1; i >= 0; i--) {
      if (_isWhitespace(_s.codeUnitAt(i))) {
        nextWhitespace = i;
      } else {
        end = i;
      }
      runEnd[i] = end;
      next[i] = nextWhitespace;
    }
    return (runEnd: runEnd, next: next);
  }
}

bool _isWhitespace(int c) => _isSpaceOrTab(c) || c == _newline;

/// Elements whose text GitHub shows, links, quotes or runs rather than says.
const _hiddenElements = {
  'a',
  'blockquote',
  'code',
  'pre',
  'script',
  'style',
  'textarea',
};

/// The searches a paragraph's links need, each moving only forward.
typedef _LinkSearches = ({
  _Parentheses parentheses,
  _Whitespace whitespace,
  _NextFinder tagEnds,
  _NextFinder lineEnds,
  _NextFinder doubleQuotes,
  _NextFinder singleQuotes,
  _NextFinder bracketEnds,
});

/// An opening `[` or `![` not yet matched: where it is in the paragraph and
/// in the said text.
typedef _OpenBracket = ({int at, int saidAt, bool image});

/// Writes what [s], one paragraph's inline Markdown, says into [said].
void _sayInline(String s, Set<String> references, StringBuffer said) {
  final out = <int>[];
  final backticks = _BacktickRuns(s);
  final commentEnds = _NextFinder(s, '-->');
  final tagEnds = _NextFinder(s, '>');
  final lineEnds = _NextFinder(s, '\n');
  final links = (
    parentheses: _Parentheses(s),
    whitespace: _Whitespace(s),
    tagEnds: _NextFinder(s, '>'),
    lineEnds: _NextFinder(s, '\n'),
    doubleQuotes: _NextFinder(s, '"'),
    singleQuotes: _NextFinder(s, "'"),
    bracketEnds: _NextFinder(s, ']'),
  );
  final elementEnds = <String, _NextFinder>{};
  final opens = <_OpenBracket>[];
  var lastBracket = -1;
  var openUnderscores = 0;
  void gap() => out.add(_space);

  var i = 0;
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    switch (c) {
      case _backslash
          when i + 1 < s.length && _isAsciiPunctuation(s.codeUnitAt(i + 1)):
        out.add(s.codeUnitAt(i + 1));
        i += 2;

      case _backtick:
        var end = i;
        while (end < s.length && s.codeUnitAt(end) == _backtick) {
          end++;
        }
        final length = end - i;
        final closer = backticks.closerAfter(i, length);
        if (closer < 0) {
          out.addAll(List.filled(length, _backtick));
          i = end;
        } else {
          gap();
          i = closer + length;
        }

      case _lt:
        final skipTo = _inlineHtmlEnd(
          s,
          i,
          commentEnds: commentEnds,
          tagEnds: tagEnds,
          lineEnds: lineEnds,
          elementEnds: elementEnds,
        );
        if (skipTo == null) {
          out.add(c);
          i++;
        } else {
          gap();
          i = skipTo;
        }

      case _bang when i + 1 < s.length && s.codeUnitAt(i + 1) == _openBracket:
        opens.add((at: i + 1, saidAt: out.length, image: true));
        out
          ..add(_bang)
          ..add(_openBracket);
        lastBracket = i + 1;
        i += 2;

      case _openBracket:
        opens.add((at: i, saidAt: out.length, image: false));
        out.add(c);
        lastBracket = i;
        i++;

      case _closeBracket:
        final hadBracketSince = lastBracket;
        lastBracket = i;
        if (opens.isEmpty) {
          out.add(c);
          i++;
          break;
        }
        final open = opens.removeLast();
        final end = _linkEnd(
          s,
          open: open.at,
          close: i,
          textIsLabel: hadBracketSince == open.at,
          references: references,
          searches: links,
        );
        if (end == null) {
          out.add(c);
          i++;
          break;
        }
        out.length = open.saidAt;
        gap();
        i = end;
        // Links don't nest, so every `[` before a link's is now plain text.
        if (!open.image) opens.clear();

      case _star || _tilde:
        gap();
        i++;

      // An `_` that can open emphasis, or close one that opened, is markup;
      // any other, such as one inside a word or after a name, is text.
      case _underscore:
        final before = i > 0 ? s.codeUnitAt(i - 1) : -1;
        final after = i + 1 < s.length ? s.codeUnitAt(i + 1) : -1;
        if (!_isAsciiAlphanumeric(before) &&
            after >= 0 &&
            !_isWhitespace(after)) {
          openUnderscores++;
          gap();
        } else if (openUnderscores > 0 &&
            before >= 0 &&
            !_isWhitespace(before) &&
            !_isAsciiAlphanumeric(after)) {
          openUnderscores--;
          gap();
        } else {
          out.add(c);
        }
        i++;

      default:
        out.add(c);
        i++;
    }
  }
  said.write(String.fromCharCodes(out));
}

/// Where inline HTML starting with the `<` at [at] ends, the hidden
/// element's content included, or null when it isn't HTML: an HTML comment,
/// or a tag closed on its own line. An autolink reads as a tag, and is
/// hidden like one, being a link. A hidden element left open runs to the
/// paragraph's end.
int? _inlineHtmlEnd(
  String s,
  int at, {
  required _NextFinder commentEnds,
  required _NextFinder tagEnds,
  required _NextFinder lineEnds,
  required Map<String, _NextFinder> elementEnds,
}) {
  if (s.startsWith('<!--', at)) {
    final end = commentEnds.from(at + 4);
    return end < 0 ? null : end + 3;
  }
  var nameStart = at + 1;
  final closing = nameStart < s.length && s.codeUnitAt(nameStart) == _slash;
  if (closing) nameStart++;
  if (nameStart >= s.length || !_isAsciiLetter(s.codeUnitAt(nameStart))) {
    return null;
  }
  var nameEnd = nameStart + 1;
  while (nameEnd < s.length &&
      (_isAsciiAlphanumeric(s.codeUnitAt(nameEnd)) ||
          s.codeUnitAt(nameEnd) == _dash)) {
    nameEnd++;
  }
  final tagEnd = tagEnds.from(nameEnd);
  final lineEnd = lineEnds.from(nameEnd);
  if (tagEnd < 0 || (lineEnd >= 0 && lineEnd < tagEnd)) return null;
  final name = s.substring(nameStart, nameEnd).toLowerCase();
  if (closing || !_hiddenElements.contains(name)) return tagEnd + 1;

  final ends = elementEnds[name] ??= _NextFinder(s, '</$name');
  var from = tagEnd + 1;
  while (true) {
    final close = ends.from(from);
    if (close < 0) return s.length;
    final after = close + 2 + name.length;
    if (after < s.length &&
        (s.codeUnitAt(after) == _gt ||
            _isSpaceOrTab(s.codeUnitAt(after)) ||
            s.codeUnitAt(after) == _newline)) {
      final end = tagEnds.from(after);
      return end < 0 ? s.length : end + 1;
    }
    from = close + 1;
  }
}

/// Where the link or image whose text runs from the `[` at [open] to the
/// `]` at [close] ends, or null when that text is plain: followed by
/// `(destination title)`, by `[label]` or `[]` naming a definition, or
/// itself naming one. [textIsLabel] says no bracket comes between, as a
/// label needs.
int? _linkEnd(
  String s, {
  required int open,
  required int close,
  required bool textIsLabel,
  required Set<String> references,
  required _LinkSearches searches,
}) {
  final next = close + 1 < s.length ? s.codeUnitAt(close + 1) : -1;
  if (next == _openParen) return _inlineLinkEnd(s, close + 1, searches);
  if (references.isEmpty) return null;
  final bracketEnds = searches.bracketEnds;
  bool defined(int from, int to) =>
      to - from <= _maxLabelLength &&
      references.contains(_normalisedLabel(s.substring(from, to)));
  if (next == _openBracket) {
    final end = bracketEnds.from(close + 2);
    if (end < 0) return null;
    final named = end == close + 2
        ? textIsLabel && defined(open + 1, close)
        : defined(close + 2, end);
    return named ? end + 1 : null;
  }
  return textIsLabel && defined(open + 1, close) ? close + 1 : null;
}

/// Where the inline link whose `(` is at [open] ends, or null when what
/// follows isn't `(destination title)`. A destination is `<...>` on one
/// line, or text with no whitespace whose parentheses pair up; a title is
/// quoted or parenthesised, after whitespace. Every search is one of
/// [searches], so this reads no stretch twice.
int? _inlineLinkEnd(String s, int open, _LinkSearches searches) {
  final closer = searches.parentheses.closerOf(open);
  if (closer < 0) return null;
  final destination = searches.whitespace.endFrom(open + 1);
  if (destination == closer) return closer + 1;
  int destinationEnd;
  if (s.codeUnitAt(destination) == _lt) {
    final gt = searches.tagEnds.from(destination);
    final line = searches.lineEnds.from(destination);
    if (gt < 0 || gt > closer || (line >= 0 && line < gt)) return null;
    destinationEnd = gt + 1;
  } else {
    final space = searches.whitespace.nextFrom(destination);
    if (space < 0 || space > closer) return closer + 1;
    destinationEnd = space;
  }
  final title = searches.whitespace.endFrom(destinationEnd);
  if (title == closer) return closer + 1;
  if (title == destinationEnd) return null;
  final titleEnd = switch (s.codeUnitAt(title)) {
    0x22 => searches.doubleQuotes.from(title + 1), // "
    0x27 => searches.singleQuotes.from(title + 1), // '
    _openParen => searches.parentheses.closerOf(title),
    _ => -1,
  };
  if (titleEnd < 0 || titleEnd >= closer) return null;
  return searches.whitespace.endFrom(titleEnd + 1) == closer
      ? closer + 1
      : null;
}
