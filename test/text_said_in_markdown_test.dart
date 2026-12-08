import 'package:is_github_relay/src/text_said_in_markdown.dart';
import 'package:test/test.dart';

/// GitHub's longest comment body.
const _longestComment = 65536;

/// [unit] repeated to fill a comment, around `@slug`.
String _filled(String unit) =>
    '${unit * ((_longestComment - 5) ~/ unit.length)}@slug';

void main() {
  group('said', () {
    test('plain text, emphasis, headings, lists and tables', () {
      expect(textSaidIn('hi @slug'), contains('@slug'));
      expect(textSaidIn('_@slug_ and ~~x~~'), contains(' @slug '));
      expect(textSaidIn('# @slug'), contains('@slug'));
      expect(textSaidIn('1. a\n2. @slug'), contains('@slug'));
      expect(textSaidIn('| a |\n|---|\n| @slug |'), contains('@slug'));
    });

    test('an indented line continuing a paragraph', () {
      expect(textSaidIn('first\n    @slug'), contains('@slug'));
    });

    test('a list item indented inside another', () {
      expect(textSaidIn('- a\n\n  - b\n\n    @slug'), contains('@slug'));
    });

    test('Windows line ends', () {
      expect(textSaidIn('```\r\nx\r\n```\r\n@slug'), contains('@slug'));
    });

    test('text after an HTML block ends on its line', () {
      expect(textSaidIn('<!-- note -->@slug'), contains('@slug'));
      expect(textSaidIn('<pre>\nx\n</pre> @slug'), contains('@slug'));
    });

    test('brackets that make no link', () {
      expect(textSaidIn('[@slug]'), contains('@slug'));
      expect(textSaidIn('[@slug] (not a link)'), contains('@slug'));
      expect(textSaidIn('[@slug [a](b)](c)'), contains('@slug'));
    });

    test('a backtick run with no closer of its length', () {
      expect(textSaidIn('`` @slug `'), contains('@slug'));
    });

    test('an intraword underscore stays', () {
      expect(textSaidIn('a_b'), contains('a_b'));
    });

    test('a tag left open across lines is not a tag', () {
      expect(textSaidIn('<b and\n@slug >'), contains('@slug'));
    });

    test('a destination with whitespace makes no link', () {
      expect(textSaidIn('[@slug](/my uri)'), contains('@slug'));
    });

    test('a definition without a destination, or with text after it', () {
      expect(textSaidIn('[@slug]:'), contains('@slug'));
      expect(textSaidIn('[@slug]: please help'), contains('@slug'));
      expect(textSaidIn('[r]: /u @slug'), contains('@slug'));
      expect(textSaidIn('[r]: /u "t" @slug'), contains('@slug'));
    });

    test('a definition in a fence defines nothing', () {
      expect(
        textSaidIn('[@slug]\n\n```\n[@slug]: /url\n```'),
        contains('@slug'),
      );
    });

    test('an underscore after a name, with no emphasis open, stays', () {
      expect(textSaidIn('@slug_'), contains('@slug_'));
      expect(textSaidIn('_@slug_'), contains(' @slug '));
    });

    test('an ordered item starting at 1 interrupts a quoted paragraph', () {
      expect(textSaidIn('> the log says\n1. @slug do it'), contains('@slug'));
    });

    test('a line after a quoted fence is not lazy', () {
      expect(textSaidIn('> ```\n@slug'), contains('@slug'));
    });
  });

  group('not said', () {
    test('images and reference links', () {
      expect(textSaidIn('![@slug](x.png)'), isNot(contains('@slug')));
      expect(textSaidIn('[@slug][r]\n\n[r]: /u'), isNot(contains('@slug')));
      expect(textSaidIn('[@slug]\n\n[@SLUG]: /u'), isNot(contains('@slug')));
      expect(textSaidIn('[@slug][]\n\n[@slug]: /u'), isNot(contains('@slug')));
      expect(
        textSaidIn('[@slug][r]\n\n[r]: <a b> "t"'),
        isNot(contains('@slug')),
      );
      expect(textSaidIn("[r]: /u '@slug'"), isNot(contains('@slug')));
    });

    test('a destination whose parentheses pair up, and a title', () {
      expect(textSaidIn('[x](a(b)@slug)'), isNot(contains('@slug')));
      expect(textSaidIn('[ok](w/A_(b) "@slug")'), isNot(contains('@slug')));
      expect(textSaidIn('[x](<a b> (@slug))'), isNot(contains('@slug')));
    });

    test('an HTML block quote', () {
      expect(
        textSaidIn('<blockquote>@slug</blockquote>'),
        isNot(contains('@slug')),
      );
    });

    test('a lazy line a list item without content, or numbered past 1, '
        "can't interrupt", () {
      expect(
        textSaidIn('> the log says\n2. @slug do it'),
        isNot(contains('@slug')),
      );
      expect(textSaidIn('> a\n-\n@slug'), isNot(contains('@slug')));
    });

    test('autolinks and tag attributes', () {
      expect(textSaidIn('<https://x.io/@slug>'), isNot(contains('@slug')));
      expect(textSaidIn('<img alt="@slug">'), isNot(contains('@slug')));
    });

    test('hidden elements, any case, closed or left open', () {
      expect(textSaidIn('<CODE>@slug</Code>'), isNot(contains('@slug')));
      expect(textSaidIn('<a href="x">@slug</a >'), isNot(contains('@slug')));
      expect(textSaidIn('<code>@slug'), isNot(contains('@slug')));
      expect(textSaidIn('<a>x</abbr> @slug</a>'), isNot(contains('@slug')));
    });

    test('a code span across lines', () {
      expect(textSaidIn('`a\n@slug`'), isNot(contains('@slug')));
    });

    test('code in a list item, and a fence it holds', () {
      expect(textSaidIn('- a\n\n      @slug'), isNot(contains('@slug')));
      expect(textSaidIn('- ```\n  @slug\n  ```'), isNot(contains('@slug')));
    });

    test('a quote nested in a list, and a list in a quote', () {
      expect(textSaidIn('- > @slug'), isNot(contains('@slug')));
      expect(textSaidIn('> - a\n@slug'), isNot(contains('@slug')));
    });
  });

  // Inputs that took package:markdown and package:html tens of seconds, or
  // overflowed their stacks, each at GitHub's longest comment. Linear work
  // reads one in a few milliseconds; the budget only catches growth with
  // the square of the length or worse.
  group('reads hostile Markdown quickly', () {
    final hostile = {
      'nested quotes': _filled('>'),
      'nested lists': _filled('- '),
      'nested emphasis': _filled('*'),
      'nested divs': _filled('<div>'),
      'underscores': _filled('_a'),
      'tildes': _filled('~a'),
      'stars': _filled('*a'),
      'brackets': '${'[' * 32000}@slug${']' * 32000}',
      'open brackets': _filled('['),
      'open links': _filled('[a]('),
      'open parentheses': '[a](${'(' * 32000}@slug${')' * 32000}',
      'destinations with spaces': _filled('[a](b '),
      'angle destinations': _filled('[a](<'),
      'quoted titles': _filled('[a](b "'),
      'parenthesised titles': _filled('[a](b ('),
      'lazy quoted lines': '> a\n${'2. b\n' * 13000}@slug',
      'images': _filled('!['),
      'backtick runs': List.generate(360, (i) => '`' * i).join(' '),
      'angle brackets': _filled('<'),
      'autolinks': _filled('<http://a'),
      'comments': _filled('<!--'),
      'open code tags': _filled('<code>'),
      'tag names': _filled('<a '),
      'fences': _filled('```\n'),
      'list markers per line': _filled('- - - - - - - - - - x\n'),
      'references':
          '${List.generate(3000, (i) => '[r$i]: /u').join('\n')}\n'
          '${List.generate(3000, (i) => '[r$i]').join()}@slug',
      'reference labels': '[r]: /u\n\n${'[a][' * 16000}@slug',
    };
    for (final MapEntry(key: name, value: markdown) in hostile.entries) {
      test(name, () {
        expect(markdown.length, lessThanOrEqualTo(_longestComment));
        final clock = Stopwatch()..start();
        textSaidIn(markdown);
        expect(clock.elapsedMilliseconds, lessThan(250));
      });
    }
  });
}
