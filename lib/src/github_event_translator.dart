import 'dart:convert';

import 'package:checked_json/checked_json.dart';
import 'package:html/dom.dart' show Element, Node, Text;
import 'package:html/parser.dart' show parseFragment;
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show AddressInExternalSystem, RepliesUnderWebAddress, UserSaid;
import 'package:is_docking_station_api/is_docking_station_api.dart';
import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart'
    show RelayedEvent, RelayedEventSource;
import 'package:is_web_address_vocabulary/is_web_address_vocabulary.dart'
    show AddressPrefix, Origin, PathPrefix;
import 'package:markdown/markdown.dart' show ExtensionSet, markdownToHtml;

import 'github_delivery_check.dart' show githubEventSource;
import 'github_said.dart' show GitHubSaid, GitHubUserId;

/// A GitHub App's slug, the name its bot is mentioned by: `@<slug>`, its bot
/// login being `<slug>[bot]`. Letters, digits and hyphens, compared
/// without case, as GitHub compares logins.
final class GitHubAppSlug {
  const GitHubAppSlug._(this.value);

  /// Lower case.
  final String value;

  /// [s] as a slug, or null unless it is one.
  static GitHubAppSlug? parse(String s) =>
      _slug.hasMatch(s) ? GitHubAppSlug._(s.toLowerCase()) : null;

  static final _slug = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]*$');

  /// Whether [text], GitHub-flavoured Markdown, mentions this App:
  /// `@<slug>` or `@<slug>[bot]` as a whole word in what the rendered text
  /// says, not in code, a link, a quote or an HTML comment. Not inside an
  /// address such as `a@slug.io` or a path, and not where the name runs on,
  /// as in `@slug-two`.
  bool isMentionedIn(String text) {
    final mention = _mention;
    return _textSaidIn(
      parseFragment(
        markdownToHtml(text, extensionSet: ExtensionSet.gitHubFlavored),
      ),
    ).any(mention.hasMatch);
  }

  RegExp get _mention => RegExp(
    '(?<![A-Za-z0-9_.\\-/@])@${RegExp.escape(value)}(?![A-Za-z0-9_\\-]|\\.[A-Za-z0-9])',
    caseSensitive: false,
  );

  /// Elements whose text is shown, linked or quoted rather than said: the
  /// ones GitHub's own mention filter skips, and quotes.
  static const _notSaidIn = {
    'pre',
    'code',
    'a',
    'style',
    'script',
    'blockquote',
  };

  /// The text nodes under [node] outside [_notSaidIn], as rendered HTML
  /// holds them, so Markdown and inline HTML are read the same way.
  static Iterable<String> _textSaidIn(Node node) sync* {
    for (final child in node.nodes) {
      switch (child) {
        case Text(:final text):
          yield text;
        case Element(:final localName) when !_notSaidIn.contains(localName):
          yield* _textSaidIn(child);
        default:
      }
    }
  }

  @override
  bool operator ==(Object other) =>
      other is GitHubAppSlug && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'GitHubAppSlug($value)';
}

/// The GitHub relay's translator, for the docking station: what each
/// delivery the relay recorded is, in the docking station's terms.
///
/// Something said is a new issue, a new pull request, or a new comment on
/// either: each is [MessageSaid] in that issue's or pull request's thread.
/// Everything else is [NothingToAdmit] for now:
///
/// - anything [agent] wrote. GitHub delivers the agent's own comments to its
///   webhook too, and each said event may start a turn, so admitting them
///   would have the agent answer itself without end;
/// - an edit or a delete, until a module can say what a message became;
/// - review comments, reviews, pushes and every other event;
/// - a body this can't read.
///
/// It keeps no state: every delivery names its repository, thread, author
/// and text, so `step` reads each one alone.
///
/// The relay records a [GitHubSaid] projection of each delivery, not its
/// body. An entry recorded raw, before the relay projected, is read from
/// the body the same way the relay would have.
///
/// Addresses: `github:<owner>/<repo>#<number>` for a thread, inside
/// `github:<owner>/<repo>`, the mission. Replies go under the thread's
/// issue in the REST API the delivery names (`repository.url`), which is
/// where GitHub takes comments on issues and pull requests alike.
///
/// Event keys are GitHub's own id for what happened, not the delivery's
/// bytes, so a redelivery has the same key even if GitHub sends it with
/// different bytes: `issue_comment.created:<comment id>`,
/// `issues.opened:<issue id>`, `pull_request.opened:<pull request id>`.
///
/// [AddressedEvent.addressedTo] is null: a repository's webhook is sent to
/// no account GitHub vouches for.
///
/// GitHub delivers everyone's messages, so each is
/// [WhetherForTheAgent.mentionsTheAgent] when it mentions [agentSlug] and
/// [WhetherForTheAgent.neitherMentionsNorRepliesToTheAgent] otherwise. A
/// thread the agent has posted in isn't followed: only a mention is for it.
final class GitHubEventTranslator implements TranslatesRelayedEvents<Null> {
  const GitHubEventTranslator({required this.agent, required this.agentSlug});

  /// The account the agent writes on GitHub as, whose own messages are
  /// never admitted. Its id, not its login, so renaming the App can't let
  /// the agent answer itself.
  final GitHubUserId agent;

  /// The agent's App, by the name people mention it by.
  final GitHubAppSlug agentSlug;

  @override
  RelayedEventSource get source => githubEventSource;

  @override
  Null get start => null;

  @override
  (Null, TranslatedEvent) step(Null state, RelayedEvent recorded) {
    final GitHubSaid? said;
    try {
      final json = JsonObject.decode(utf8.decode(recorded.bytes));
      said = GitHubSaid.isProjection(json)
          ? GitHubSaid.fromProjection(json)
          : GitHubSaid.fromDelivery(json);
    } on FormatException {
      // The relay records every authentic delivery, read or not, so this is
      // a body that isn't what its shape promised: nothing to admit, rather
      // than a fold that stops at it every time the docking station starts.
      return (null, const NothingToAdmit());
    }
    if (said == null || said.author == agent) {
      return (null, const NothingToAdmit());
    }
    final forTheAgent = agentSlug.isMentionedIn(said.text)
        ? WhetherForTheAgent.mentionsTheAgent
        : WhetherForTheAgent.neitherMentionsNorRepliesToTheAgent;
    return (null, _event(said, forTheAgent) ?? const NothingToAdmit());
  }

  /// [said] as the docking station's event, or null when a part of it isn't
  /// one the docking station takes.
  static MessageSaid? _event(GitHubSaid said, WhetherForTheAgent forTheAgent) {
    final GitHubSaid(:repository, :number, :apiRepository, :text) = said;
    final address = AddressInExternalSystem.parse('github:$repository#$number');
    final origin = Origin.parse(apiRepository.origin);
    final thread = PathPrefix.parse('${apiRepository.path}/issues/$number/');
    if (address == null ||
        origin == null ||
        thread == null ||
        text.trim().isEmpty) {
      return null;
    }
    return MessageSaid(
      addressInExternalSystem: address,
      containingAddress: AddressInExternalSystem.parse('github:$repository'),
      addressedTo: null,
      replyEndpoint: RepliesUnderWebAddress(AddressPrefix.of(origin, thread)),
      conversationKind: said.kind,
      forTheAgent: forTheAgent,
      key: said.key,
      node: UserSaid(
        author: said.author.actor,
        source: said.source,
        text: text,
      ),
    );
  }
}
