/// What a GitHub delivery says, as far as the translator reads it, and the
/// projection the relay records in place of the delivery's body.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:checked_json/checked_json.dart';
import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show ConversationKind;

/// The three events that say something, each named as its event key starts.
enum GitHubSaidEvent {
  issueCommentCreated('issue_comment.created'),
  issuesOpened('issues.opened'),
  pullRequestOpened('pull_request.opened');

  const GitHubSaidEvent(this.wire);

  final String wire;

  static GitHubSaidEvent? parse(String wire) {
    for (final e in values) {
      if (e.wire == wire) return e;
    }
    return null;
  }
}

/// The delivery `action`s that can say something, each named as GitHub
/// spells it.
enum _Action {
  created,
  opened;

  /// The action GitHub calls [name], or null for any other.
  static _Action? parse(String name) => _Action.values.asNameMap()[name];
}

/// A repository's `visibility`, each case named as GitHub spells it.
enum _RepositoryVisibility {
  public,
  private,
  internal;

  /// The visibility GitHub calls [name], or null for one it has added since.
  static _RepositoryVisibility? parse(String name) =>
      _RepositoryVisibility.values.asNameMap()[name];
}

/// A new issue, pull request or comment: what the translator reads from a
/// delivery, and all the relay records of one.
final class GitHubSaid {
  const GitHubSaid._({
    required this.event,
    required this.id,
    required this.repository,
    required this.apiRepository,
    required this.number,
    required this.author,
    required this.text,
    required this.kind,
  });

  /// The projection the relay records for a delivery's raw [body]: this
  /// read from it, or [nothingSaid] when the body is some other event or
  /// one this can't read.
  static JsonObject projectionOf(Uint8List body) {
    try {
      final said = fromDelivery(JsonObject.decode(utf8.decode(body)));
      return said?.toProjection() ?? nothingSaid;
    } on FormatException {
      return nothingSaid;
    }
  }

  /// The projection of a delivery that says nothing the translator reads.
  /// The relay records it all the same, since a 2xx means recorded.
  static final nothingSaid = JsonObject.of({_version: 1});

  /// Whether [json] is a projection, not a raw delivery recorded before
  /// the relay projected.
  static bool isProjection(JsonObject json) => json.has(_version);

  /// The key that marks a projection, and its version.
  static const _version = 'github_said';

  /// The projection [json] as something said, or null when it says
  /// nothing. Throws [FormatException] when it isn't a version-1 projection.
  static GitHubSaid? fromProjection(JsonObject json) {
    if (json.integer(_version) != 1) {
      throw const FormatException('not a version-1 github_said projection');
    }
    final wire = json.stringOrNull('event');
    if (wire == null) return null;
    final event = GitHubSaidEvent.parse(wire);
    final kind = ConversationKind.parse(json.string('kind'));
    final apiRepository = _webAddress(json.string('repository_url'));
    if (event == null || kind == null) {
      throw const FormatException('a projection names an unknown case');
    }
    return GitHubSaid._(
      event: event,
      id: json.integer('id'),
      repository: json.string('repository'),
      apiRepository: apiRepository,
      number: json.integer('number'),
      author: json.integer('author'),
      text: json.string('text'),
      kind: kind,
    );
  }

  /// The raw delivery [json] as something said, or null when it is some
  /// other event. Throws [FormatException] when it has the shape of one but
  /// a field of it doesn't.
  ///
  /// `X-GitHub-Event` sits outside the HMAC, so an event is told by the
  /// signed body's shape: an `action`, and which of `comment`, `issue` and
  /// `pull_request` it carries.
  static GitHubSaid? fromDelivery(JsonObject json) {
    final name = json.stringOrNull('action');
    final action = name == null ? null : _Action.parse(name);
    final repo = json.objectOrNull('repository');
    if (action == null || repo == null) return null;
    final fullName = repo.string('full_name');
    final kind = _kindOf(repo);
    final apiRepository = _webAddress(repo.string('url'));
    switch ((
      action,
      json.objectOrNull('comment'),
      json.objectOrNull('issue'),
      json.objectOrNull('pull_request'),
      json.has('review'),
    )) {
      case (_Action.created, final comment?, final issue?, null, false):
        return GitHubSaid._(
          event: GitHubSaidEvent.issueCommentCreated,
          id: comment.integer('id'),
          repository: fullName,
          apiRepository: apiRepository,
          number: issue.integer('number'),
          author: _author(comment),
          text: comment.stringOrNull('body') ?? '',
          kind: kind,
        );
      case (_Action.opened, null, final issue?, null, false):
        return _opened(
          GitHubSaidEvent.issuesOpened,
          fullName,
          apiRepository,
          kind,
          issue,
        );
      case (_Action.opened, null, null, final pull?, false):
        return _opened(
          GitHubSaidEvent.pullRequestOpened,
          fullName,
          apiRepository,
          kind,
          pull,
        );
      default:
        return null;
    }
  }

  static GitHubSaid _opened(
    GitHubSaidEvent event,
    String fullName,
    Uri apiRepository,
    ConversationKind kind,
    JsonObject opened,
  ) {
    final body = opened.stringOrNull('body') ?? '';
    final title = opened.string('title');
    return GitHubSaid._(
      event: event,
      id: opened.integer('id'),
      repository: fullName,
      apiRepository: apiRepository,
      number: opened.integer('number'),
      author: _author(opened),
      text: body.isEmpty ? title : '$title\n\n$body',
      kind: kind,
    );
  }

  /// [s] as an http(s) address with a host. Checked here, since
  /// `Uri.origin` throws a StateError, not a FormatException, on anything
  /// else.
  static Uri _webAddress(String s) {
    final uri = Uri.tryParse(s);
    if (uri == null ||
        !uri.hasAuthority ||
        !(uri.isScheme('https') || uri.isScheme('http'))) {
      throw const FormatException('repository.url is not a web address');
    }
    return uri;
  }

  /// A public repository's threads anyone on GitHub may find and read; a
  /// private or internal one's only those it lets in. GitHub Enterprise
  /// sends `visibility`; older payloads carry only `private`.
  static ConversationKind _kindOf(JsonObject repo) => switch ((
    repo.stringOrNull('visibility'),
    repo.booleanOrNull('private'),
  )) {
    (final named?, _) => switch (_RepositoryVisibility.parse(named)) {
      _RepositoryVisibility.public => ConversationKind.publicChannel,
      _RepositoryVisibility.private ||
      _RepositoryVisibility.internal => ConversationKind.privateChannel,
      null => ConversationKind.notKnown,
    },
    (null, false) => ConversationKind.publicChannel,
    (null, true) => ConversationKind.privateChannel,
    (null, null) => ConversationKind.notKnown,
  };

  static int _author(JsonObject written) =>
      written.object('user').integer('id');

  /// This as the relay records it.
  JsonObject toProjection() => JsonObject.of({
    _version: 1,
    'event': event.wire,
    'id': id,
    'repository': repository,
    'repository_url': apiRepository.toString(),
    'number': number,
    'author': author,
    'text': text,
    'kind': kind.wire,
  });

  final GitHubSaidEvent event;

  /// GitHub's id for the comment, issue or pull request.
  final int id;

  /// `<owner>/<repo>`.
  final String repository;

  /// The repository in the REST API, such as
  /// `https://api.github.com/repos/<owner>/<repo>`.
  final Uri apiRepository;

  /// The issue's or pull request's number.
  final int number;

  /// The author's GitHub user id, as the delivery gave it.
  final int author;

  /// A comment's body, or an issue's or pull request's title and body.
  final String text;

  /// Who may read the thread, from the repository's visibility.
  final ConversationKind kind;

  /// GitHub's own id for what happened, so a redelivery has the same key
  /// even if its bytes differ.
  String get key => '${event.wire}:$id';

  /// The message's place on GitHub.
  String get source => switch (event) {
    GitHubSaidEvent.issueCommentCreated =>
      '$repository/issues/comments/$id',
    GitHubSaidEvent.issuesOpened ||
    GitHubSaidEvent.pullRequestOpened => '$repository/issues/$number',
  };
}
